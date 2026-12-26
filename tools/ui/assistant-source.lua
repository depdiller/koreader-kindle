local Device = require("device")
local dbg = require("dbg")
local Dialogs = require("koassistant_dialogs")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local translate = require("koassistant_gettext")

local Source = {}

local function close(widget)
    UIManager:close(widget)
    UIManager:forceRePaint()
end

local function openSource(owner, tap, label, above)
    UIManager:forceRePaint()
    local subtitle = assert(owner._titlebar.subtitle_widget)
    if label then
        assert(subtitle.text == translate(label) .. "  ›" and not subtitle:isTruncated(), subtitle.text)
    end
    local target = owner:getSentBookTextTouchArea()
    tap(target.x + math.floor(target.w / 2), target.y + math.floor(target.h / 2))
    local panel = assert(owner._actions_menu, "Tapping the title did not open the request source")
    assert(panel.title == translate("Book text sent"))
    local header = owner._titlebar.dimen
    local box = panel.frame.dimen
    if above then
        assert(box.y + box.h < header.y, "Moved answer's title was covered")
    else
        assert(box.y > header.y + header.h, "Answer's title was covered")
    end
    assert(box.y >= 0 and box.y + box.h <= Device.screen:getHeight())
    return panel
end

local function findUpvalue(scope, name)
    for index = 1, debug.getinfo(scope, "u").nups do
        local key, value = debug.getupvalue(scope, index)
        if key == name then return index, value end
    end
    error("Could not find " .. name)
end

local function checkSavedRetry(reader, history)
    local browser = setmetatable({}, { __index = require("koassistant_chat_history_dialog") })
    local chat = { id = "saved-retry", timestamp = os.time(), messages = history:getMessages() }
    local manager = {
        getChatById = function() return chat end,
        setLastOpenedChat = function() end,
    }
    browser:continueChat(reader, reader.document.file, chat, manager, { features = {
        auto_save_chats = false, auto_save_all_chats = false,
    } })
    local owner = assert(browser.current_chat_viewer)
    local _, add = findUpvalue(owner.onAskQuestion, "addMessage")
    local slot, query = findUpvalue(add, "queryChatGPT")
    local requests = 0
    local expected_messages = #chat.messages + 1
    debug.setupvalue(add, slot, function(messages, _, callback)
        requests = requests + 1
        assert(#messages == expected_messages, "A failed saved-chat question persisted into the next request")
        assert(messages[#messages].content == (requests == 1 and "First question" or "Retry question"))
        if requests == 1 then
            callback(false, nil, "Fixture error")
        else
            callback(true, "Answer after retry.")
        end
    end)
    local function ask(question)
        local next_tick, submit = UIManager.nextTick
        UIManager.nextTick = function(_, callback) submit = callback end
        local ok, err = pcall(owner.onAskQuestion, owner, question)
        UIManager.nextTick = next_tick
        assert(ok, err)
        local loading = UIManager:getTopmostVisibleWidget()
        assert(submit, "The saved chat did not schedule its question")()
        close(loading)
    end
    local ok, err = xpcall(function()
        ask("First question")
        assert(browser.current_chat_viewer == owner and #owner.original_history:getMessages() == #chat.messages)
        local error_message = UIManager:getTopmostVisibleWidget()
        assert(error_message ~= owner)
        close(error_message)
        ask("Retry question")
        local replied = assert(browser.current_chat_viewer)
        assert(requests == 2 and replied ~= owner)
        assert(#replied.original_history:getMessages() == expected_messages + 1)
        close(replied)
    end, debug.traceback)
    debug.setupvalue(add, slot, query)
    assert(ok, err)
end

function Source.checkRequests(reader, output, replaceQuery, tap)
    local actions = require("prompts/actions")
    local History = require("koassistant_message_history")
    local Builder = require("message_builder")
    local selection = "A coastal current moves past the reef."
    local nearby = "The almanac marks the route."
    local outgoing
    local restore = replaceQuery(function(messages, _, callback)
        outgoing = messages[#messages].content
        callback(true, "Answer from the local request fixture.")
    end)
    local function direct(action, text, features)
        features.auto_save_all_chats = false
        Dialogs.executeDirectAction(reader, action, text, { features = features }, reader.koassistant)
        UIManager:forceRePaint()
        return assert(_G.ActiveChatViewer or UIManager:getTopmostVisibleWidget())
    end

    local ok, err = xpcall(function()
        local content, sources = Builder.build{
            prompt = { prompt = "{surrounding_context}\nExplain." },
            context = "highlight",
            data = { highlighted_text = "reef", selection_source = "selection",
                surrounding_context = "Literal {highlighted_text} appears here." },
        }
        assert(content:find("Literal {highlighted_text} appears here.", 1, true))
        assert(content:find('Selected text:\n"reef"', 1, true) and #sources == 2)
        content, sources = Builder.build{
            prompt = { prompt = "Explain." }, context = "highlight",
            data = { highlighted_text = "reef", selection_source = "selection",
                surrounding_context = nearby, additional_input = nearby },
        }
        assert(content:find(nearby, 1, true) and #sources == 1 and sources[1].kind == "selection",
            "A question that repeats nearby text was mistaken for a book source")

        content, sources = Builder.build{
            prompt = { prompt = "{annotations_section}" }, context = "book",
            data = { annotations = nearby, _annotations_degraded = true },
        }
        assert(content:find(nearby, 1, true) and #sources == 1 and sources[1].kind == "highlights")

        for _, full_page in ipairs({ false, true }) do
            local owner = direct(actions.special.translate, selection, {
                is_full_page_translate = full_page, translate_hide_highlight_mode = "always_hide",
            })
            assert(outgoing:find(selection, 1, true) and not outgoing:find(nearby, 1, true))
            local panel = openSource(owner, tap, full_page and "Sent: page text" or "Sent: selected text only")
            assert(panel.text == translate(full_page and "Page text" or "Selected text") .. "\n" .. selection)
            if full_page then Device.screen:shot(output .. "/source-ai-translate-page.png") end
            close(owner)
            assert(not UIManager:isWidgetShown(panel))
        end

        local wiki = actions.getById("wiki")
        local cache = require("koassistant_action_cache")
        cache.clearWikiEntry(reader.document.file, "highlight", selection)
        local before_wiki = outgoing
        local first_wiki = direct(wiki, selection, {})
        assert(outgoing ~= before_wiki and outgoing:find(selection, 1, true))
        local first_panel = openSource(first_wiki, tap, "Sent: selected text only")
        local expected = first_panel.text
        close(first_wiki)
        outgoing = nil
        local cached_wiki = direct(wiki, selection, {})
        local cached_panel = openSource(cached_wiki, tap, "Sent: selected text only")
        assert(not outgoing and cached_panel.text == expected, "AI Wiki lost the source on cached reopen")
        close(cached_wiki)
        cache.clearWikiEntry(reader.document.file, "highlight", selection)

        local synthetic_sources
        Dialogs.executeActionForResult(wiki, "Almanac (X-Ray entity)", reader, { features = {
            _forced_surrounding_context = "AI-generated X-Ray description.",
        } }, reader.koassistant, nil, function(result, metadata)
            assert(result, metadata)
            synthetic_sources = metadata.sent_book_sources
        end)
        assert(outgoing:find("Almanac (X-Ray entity)", 1, true) and not synthetic_sources,
            "Wiki misidentified an X-Ray entity as selected book text")

        local long_original = ("An almanac describes the route over the reef.\n\n"):rep(80)
        local moved = direct(actions.special.translate, long_original, { translate_hide_highlight_mode = "always_hide" })
        -- Move the header close to the edge, independently of the answer toolbar height.
        local header = moved._titlebar.dimen
        moved.movable._moved_offset_y = Device.screen:getHeight() - header.y - 2 * header.h
        UIManager:setDirty(moved, "ui")
        UIManager:forceRePaint()
        local moved_panel = openSource(moved, tap, "Sent: selected text only", true)
        assert(moved_panel.scroll_text_w.htmlbox_widget.page_count > 1)
        close(moved)

        local bulk_text = ("Бухта под маяком. "):rep(1000)
        local bulk_history = History:new()
        bulk_history:addUserMessage(bulk_text, true, nil, {{ kind = "book", text = bulk_text }})
        local evidence = bulk_history:getBookSources()
        assert(#evidence == 1 and evidence[1].truncated and #evidence[1].text <= 16384)
        assert(require("util").fixUtf8(evidence[1].text) == evidence[1].text)
        local file = reader.document.file
        assert(cache.setSummaryCache(file, "Summary from the local fixture.", 1, {
            sent_book_sources = evidence, full_document = true,
        }))
        reader.koassistant:showCacheViewer{
            name = translate("Summary"), key = cache.SUMMARY_CACHE_KEY, data = assert(cache.getSummaryCache(file)),
        }
        local summary = UIManager:getTopmostVisibleWidget()
        local summary_panel = openSource(summary, tap, "Book text sent")
        assert(summary_panel.text:find(translate("Book text"), 1, true))
        assert(summary_panel.scroll_text_w.htmlbox_widget.page_count > 1)
        close(summary)
        assert(cache.clearArtifact(file, cache.SUMMARY_CACHE_KEY))

        local xray = require("json").encode{ type = "fiction", current_state = { summary = "A coastal fixture." } }
        assert(cache.setXrayCache(file, xray, 1, { sent_book_sources = evidence, full_document = true }))
        reader.koassistant:showCacheViewer{
            name = "X-Ray", key = cache.XRAY_CACHE_KEY, data = assert(cache.getXrayCache(file)),
        }
        UIManager:forceRePaint()
        local browser = require("koassistant_xray_browser")
        local menu = assert(browser.menu)
        assert(menu.item_table[1].text == translate("Book text sent") .. "  ›")
        local slot = menu.item_group[1].dimen
        tap(slot.x + math.floor(slot.w / 2), slot.y + math.floor(slot.h / 2))
        local xray_panel = assert(browser._source_viewer)
        assert(xray_panel.scroll_text_w.htmlbox_widget.page_count > 1)
        Device.screen:shot(output .. "/source-xray.png")
        close(xray_panel)
        assert(not browser._source_viewer and UIManager:getTopmostVisibleWidget() == menu)
        assert(not xray_panel.scroll_text_w.htmlbox_widget.document)
        menu.item_table[1].callback()
        xray_panel = assert(browser._source_viewer)
        close(menu)
        assert(not browser.menu and not browser._source_viewer and not UIManager:isWidgetShown(xray_panel))
        assert(cache.clearArtifact(file, cache.XRAY_CACHE_KEY))
        assert(cache.describeBookSource({ sent_book_sources = {}, source_mode = "summary" }) == translate("No book text sent"))

        local typed = direct(actions.getById("dictionary"), "typed-only", {
            _no_context_available = true, dictionary_context_mode = "sentence",
        })
        assert(typed.title == "Dict AI" and outgoing:find("typed-only", 1, true) and not typed._show_sent_book_text)
        close(typed)

        for _, include in ipairs({ false, true }) do
            local compose = Dialogs.showChatGPTDialog(reader, selection, { features = {
                auto_save_all_chats = false, auto_save_chats = false, _focused_composer = true,
                _compose_nearby_text = nearby, _compose_include_nearby = include,
            } }, nil, reader.koassistant)
            compose:setInputText("What is the author describing?", true)
            local schedule, submit = UIManager.scheduleIn
            UIManager.scheduleIn = function(self, delay, callback, ...)
                if delay == 0.1 then
                    submit = callback
                else
                    return schedule(self, delay, callback, ...)
                end
            end
            local ok_send, send_error = pcall(compose.button_table:getButtonById("send").callback)
            UIManager.scheduleIn = schedule
            assert(ok_send, send_error)
            assert(submit, "The composer did not schedule its request")()
            local owner = assert(_G.ActiveChatViewer)
            assert(outgoing:find(selection, 1, true) and (outgoing:find(nearby, 1, true) ~= nil) == include)
            local panel = openSource(owner, tap, include and "Sent: selected and nearby text" or "Sent: selected text only")
            assert(panel.text:find(selection, 1, true) and (panel.text:find(nearby, 1, true) ~= nil) == include)
            if include then
                Device.screen:shot(output .. "/source-ask-ai.png")
                owner.pin_callback(owner)
                UIManager:forceRePaint()
                local prompt = assert(owner._actions_menu)
                local button = assert(prompt.button_table:getButtonById("ok"))
                button.callback()
                local pins = require("koassistant_pinned_manager")
                local file = reader.document.file
                local pin = assert(pins.getPinnedForDocument(file)[1])
                assert(pin.sent_book_sources and #pin.sent_book_sources == 2)
                assert(pins.removePin(file, pin.id))
                if UIManager:getTopmostVisibleWidget() ~= owner then close(UIManager:getTopmostVisibleWidget()) end
            end

            local encoded = require("json").encode(owner._message_history:getMessages())
            local saved = History:fromSavedMessages(require("json").decode(encoded))
            local saved_viewer = require("koassistant_chatgptviewer"):new{
                title = "A saved chat", text = owner.text, original_history = saved,
            }
            close(owner)
            UIManager:show(saved_viewer)
            local saved_panel = openSource(saved_viewer, tap)
            assert(saved_panel.text == panel.text, "Restoring history lost the sent book text")
            close(saved_viewer)
            if include then checkSavedRetry(reader, saved) end
        end
    end, debug.traceback)
    restore()
    assert(ok, err)
end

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

function Source.checkLifecycle(reader, output, replaceQuery, tap, finish)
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

return Source
