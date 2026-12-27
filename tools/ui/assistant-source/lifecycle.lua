local controls = ...
local Device = controls.Device
local dbg = controls.dbg
local Dialogs = controls.Dialogs
local Event = controls.Event
local UIManager = controls.UIManager
local close = controls.close
local openSource = controls.openSource

local function measure()
    -- Drain dirty callbacks even if _checkTasks dispatched us before repaint.
    -- A compiled trace can pin a closed widget through a callback constant.
    -- Drop the trace cache before every sample, leaving all Lua roots intact.
    UIManager:forceRePaint()
    require("jit").flush()
    collectgarbage("collect")
    collectgarbage("collect")
    local status = assert(io.open("/proc/self/status"))
    local rss = assert(status:read("*a"):match("VmRSS:%s+(%d+)"))
    status:close()
    local fd = 0
    for name in require("libs/libkoreader-lfs").dir("/proc/self/fd") do
        if tonumber(name) then fd = fd + 1 end
    end
    return tonumber(rss), collectgarbage("count"), fd
end

return function(reader, output, replaceQuery, tap, finish)
    local screen = Device.screen
    local initial_rotation = screen:getRotationMode()
    local rotation = (initial_rotation + 1) % 4
    local limit = tonumber(os.getenv("KINDLE_ASSISTANT_SOURCE_CYCLES")) or 10
    local report = assert(io.open(output .. "/source-lifecycle.tsv", "w"))
    report:write("cycle\trss_kib\tlua_kib\topen_fds\tretained_widgets\n")
    local restore = replaceQuery(function(_, _, callback) callback(true, "A short answer.") end)
    local near = ("The almanac describes a safe crossing along the coast.\n\n"):rep(95) .. "End of the source."
    local source_settings = { features = {
        auto_save_all_chats = false, dictionary_context = near, dictionary_context_mode = "paragraph",
    } }
    local selection = "The moon rose over the channel."
    local action = require("prompts/actions").getById("explain")
    local windows = setmetatable({}, { __mode = "v" })
    local round, expected_fds = 0
    local sample_count = math.min(15, math.floor((limit - 2) / 2))
    local first_samples, final_samples = 0, 0
    local function endTest(ok, err)
        report:close()
        restore()
        finish(ok, err)
    end
    local function checked(fn)
        return function()
            local ok, err = xpcall(fn, debug.traceback)
            if not ok then endTest(false, err) end
        end
    end
    local function start()
        Dialogs.executeDirectAction(reader, action, selection, source_settings, reader.koassistant)
        return assert(_G.ActiveChatViewer)
    end
    local function toEnd(panel)
        local scroll = panel.scroll_text_w
        assert(scroll.htmlbox_widget.page_count > 2 and scroll:scrollText(1))
        scroll:scrollToRatio(1)
        UIManager:forceRePaint()
        assert(scroll.v_scroll_bar.high == 1 and scroll.v_scroll_bar.low > 0)
    end
    local function freed(panel)
        local html = panel.scroll_text_w.htmlbox_widget
        assert(not UIManager:isWidgetShown(panel) and not html.document and not html.bb,
            "Closed request source retained an HTML document or raster")
    end
    local function checkOverlayRefresh(panel, action)
        local frame = panel.frame.dimen:copy()
        local log, previous_count = dbg.v, UIManager.refresh_count
        local updates = 0
        -- A partial refresh would be promoted to a flash at this count.
        UIManager.refresh_count = UIManager.FULL_REFRESH_COUNT - 2
        dbg.v = function(self, message, update, ...)
            if message == "triggering refresh" then
                assert(update.mode == "ui" and frame:contains(update.region),
                    ("Source refresh %s %s outside %s"):format(update.mode, tostring(update.region), tostring(frame)))
                updates = updates + 1
            end
            return log(self, message, update, ...)
        end
        local ok, result = xpcall(action, debug.traceback)
        dbg.v, UIManager.refresh_count = log, previous_count
        assert(ok, result)
        assert(updates > 0, "Opening or closing a source did not request a refresh")
        return result
    end
    local cycle
    local function checkXrayRotation()
        local browser = setmetatable({}, { __index = require("koassistant_xray_browser") })
        browser:show({ type = "fiction", current_state = { summary = "A coastal fixture." } },
            { title = "Fixture", sent_book_sources = {{ kind = "book", text = near }} }, reader)
        local menu = assert(browser.menu)
        menu.item_table[1].callback()
        local panel = assert(browser._source_viewer)
        toEnd(panel)
        UIManager:sendEvent(Event:new("SetRotationMode", rotation))
        UIManager:scheduleIn(0.3, checked(function()
            local rotated = assert(browser._source_viewer)
            freed(panel)
            assert(screen:getRotationMode() == rotation and rotated.scroll_text_w.v_scroll_bar.high == 1)
            UIManager:sendEvent(Event:new("SetRotationMode", initial_rotation))
            UIManager:scheduleIn(0.3, checked(function()
                local restored = assert(browser._source_viewer)
                freed(rotated)
                assert(screen:getRotationMode() == initial_rotation and restored.scroll_text_w.v_scroll_bar.high == 1)
                close(menu)
                freed(restored)
                UIManager:tickAfterNext(cycle)
            end))
        end))
    end
    cycle = checked(function()
        local rss, heap, fds = measure()
        local retained = {}
        for name in pairs(windows) do retained[#retained + 1] = name end
        report:write(("%d\t%d\t%.1f\t%d\t%d\n"):format(round, rss, heap, fds, #retained))
        report:flush()
        if round >= 2 then
            assert(#retained == 0, ("Cycle %d retained closed widgets after GC: %s")
                :format(round, table.concat(retained, ", ")))
            expected_fds = expected_fds or fds
            assert(expected_fds == fds, "Opening request sources leaked file descriptors")
        end
        if round > 2 and round <= 2 + sample_count then first_samples = first_samples + heap end
        if round > limit - sample_count then final_samples = final_samples + heap end
        if round == limit then
            -- Sample after warm-up and after stress to smooth out temporary allocations
            -- from the event loop. Weak references and descriptors are checked every cycle.
            if sample_count > 0 then
                local growth = (final_samples - first_samples) / sample_count
                assert(growth < 256, ("Mean Lua heap grew by %.1f KiB after repeated source windows"):format(growth))
            end
            return endTest(true)
        end
        round = round + 1
        local owner = start()
        local panel = openSource(owner, tap)
        assert(panel.text:find("End of the source.", 1, true))
        if round == 1 then
            local scenario = assert(os.getenv("KINDLE_ASSISTANT_CHAT_SCENARIO")):gsub("[^/]+$", "quote-scroll.lua")
            dofile(scenario).check(panel, panel.scroll_text_w)
            toEnd(panel)
            Device.screen:shot(output .. "/source-last-page.png")
            UIManager:broadcastEvent(Event:new("SetRotationMode", rotation))
            UIManager:scheduleIn(0.3, checked(function()
                local rotated = assert(_G.ActiveChatViewer)
                local new_panel = assert(rotated._actions_menu)
                freed(panel)
                assert(rotated ~= owner and new_panel.scroll_text_w.v_scroll_bar.high == 1)
                UIManager:broadcastEvent(Event:new("SetRotationMode", initial_rotation))
                UIManager:scheduleIn(0.3, checked(function()
                    local restored = assert(_G.ActiveChatViewer)
                    local restored_panel = assert(restored._actions_menu)
                    freed(new_panel)
                    assert(restored_panel.scroll_text_w.v_scroll_bar.high == 1)
                    close(restored)
                    freed(restored_panel)
                    checkXrayRotation()
                end))
            end))
        else
            toEnd(panel)
            windows.answer, windows.source = owner, panel
            if round % 2 == 0 then
                local reopened
                if round == 2 then
                    checkOverlayRefresh(panel, function() close(panel) end)
                    reopened = checkOverlayRefresh(panel, function() return openSource(owner, tap) end)
                else
                    close(panel)
                    assert(UIManager:getTopmostVisibleWidget() == owner)
                    reopened = openSource(owner, tap)
                end
                freed(panel)
                windows.reopened = reopened
                close(owner)
                freed(reopened)
            else
                close(owner)
                freed(panel)
            end
            assert(not UIManager:isWidgetShown(owner) and _G.ActiveChatViewer ~= owner and not owner._actions_menu,
                "Closing the answer did not release its window or source slot")
            UIManager:tickAfterNext(cycle)
        end
    end)
    cycle()
end
