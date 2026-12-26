local ffi = require("ffi")
local ffiutil = require("ffi/util")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local time = require("ui/time")

local function writeResponse(fd, text)
    ffiutil.writeToFD(fd, text, true)
end

return function(reader, _, output, finish)
    local StreamHandler = require("stream_handler")
    local viewer = require("koassistant_chatgptviewer"):new{
        title = "Fixture",
        text = "A streamed fixture is available to read.",
        configuration = { features = { render_markdown = false } },
        _ui = reader,
    }
    UIManager:show(viewer)
    UIManager:forceRePaint()
    local inner = viewer.scroll_text_w.text_widget
    local x, y = inner:_getXYForCharPos(8)
    local point = Geom:new{ x = inner.dimen.x + x, y = inner.dimen.y + y + 3 }
    local function selectAnswer()
        for _, name in ipairs({ "hold", "hold_release" }) do
            UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = point, time = time.now() }))
        end
        local menu = assert(viewer._text_selection_popup, "The answer selection did not open its menu")
        UIManager:forceRePaint()
        assert(inner.highlight_rects, "Answer selection is not visible")
        return menu
    end
    local menu = selectAnswer()
    UIManager:close(menu)
    assert(not viewer._text_selection_popup and not inner.highlight_rects
        and UIManager:getTopmostVisibleWidget() == viewer,
        "Directly closing the answer menu retained the selection")
    menu = selectAnswer()
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", pos = Geom:new{ x = 1, y = 1 }, time = time.now() }))
    assert(not UIManager:isWidgetShown(menu) and not inner.highlight_rects
        and UIManager:getTopmostVisibleWidget() == viewer, "Outside tap did not dismiss only the answer menu")
    menu = selectAnswer()
    Device.screen:shot(output .. "/answer-selection-menu.png")
    UIManager:close(viewer)
    assert(not UIManager:isWidgetShown(menu) and UIManager:getTopmostVisibleWidget() == reader,
        "Closing the answer retained a selection menu")
    local body = 'data: {"choices":[{"delta":{"content":"fixture"}}]}'
    local ndjson_body = '{"message":{"content":"fixture"}}'
    local reasoning_only = 'data: {"choices":[{"delta":{"reasoning_content":"working"}}]}'
    local sse_error = 'data: {"error":{"message":"provider failed"}}'
    local ndjson_error = '{"error":"provider failed"}'
    local connection_error = 'Connection error: disconnected'
    local transport_status = 'X-NON-200-STATUS:' .. connection_error
    local function contentEvent(text)
        return "data: " .. require("json").encode({ choices = { { delta = { content = text } } } }) .. "\n\n"
    end
    local long_text = ("A streamed line of the fixture.\n"):rep(140) .. "Last streamed line."
    local long_response = "data: " .. require("json").encode({
        choices = { { delta = { content = long_text } } },
    }) .. "\n\n"
    local cases = {
        { response = body .. '\n\ndata: [DONE]\n\n', content = "fixture" },
        { response = contentEvent("<th") .. contentEvent("ink>reason</Th")
            .. contentEvent("ink>fixture") .. "data: [DONE]\n\n", content = "fixture", reasoning = "reason" },
        { response = contentEvent("<3") .. "data: [DONE]\n\n", content = "<3" },
        { response = contentEvent("<") .. "data: [DONE]\n\n", content = "<" },
        { response = body .. '\n\ndata: {"choices":1}\n\n',
            error = "Failed to parse the AI response", partial = "fixture" },
        { response = body, content = "fixture" },
        { response = ndjson_body, content = "fixture" },
        { response = '{"done":true,"message":{"content":"fixture"}}', content = "fixture" },
        { response = ndjson_body .. '\n' .. ndjson_error, error = "provider failed", partial = "fixture" },
        { response = body .. '\n\n' .. sse_error .. '\n\n', error = "provider failed", partial = "fixture" },
        { response = body .. '\r\n\r\n' .. transport_status, error = connection_error, partial = "fixture" },
        { response = transport_status, error = connection_error },
        { response = reasoning_only .. '\n\n' .. sse_error, error = "provider failed" },
        { response = body, cancel = "waiting", error = "Request cancelled by user." },
        { response = body .. "\n\n", cancel = "content", partial = "fixture", error = "Request cancelled by user." },
        { response = long_response, cancel = "content", manual_scroll = true, partial = long_text, error = "Request cancelled by user." },
        { response = body .. "\n\n", cancel = "content", rotate = true, partial = "fixture", error = "Request cancelled by user." },
        { response = body .. "\n\n", cancel = "content", close_dialog = true, partial = "fixture", error = "Request cancelled by user." },
    }
    local scheduleIn = UIManager.scheduleIn
    local tasks
    local updater_watchdog
    local shorten_update_timeout = false
    function UIManager:scheduleIn(seconds, action, ...)
        local source = debug.getinfo(action, "S").source
        if source:match("/stream_handler%.lua$") and seconds ~= 0.1 then
            -- The 0.1s child reaper is allowed to outlive the dialog.
            tasks[action] = seconds
        elseif source:match("/koassistant_async_pipe%.lua$") and seconds == 15 then
            updater_watchdog = action
            if shorten_update_timeout then seconds = 0.1 end
        end
        return scheduleIn(self, seconds, action, ...)
    end
    local function done(ok, error)
        UIManager.scheduleIn = scheduleIn
        finish(ok, error)
    end
    local function assertReaped(callback)
        local pid = tostring(ffi.C.getpid())
        UIManager:scheduleIn(0.25, function()
            local children = assert(io.open("/proc/self/task/" .. pid .. "/children"))
            local remaining = children:read("*a")
            children:close()
            if remaining ~= "" then
                done(false, "AI subprocess was not reaped")
            else
                callback()
            end
        end)
    end

    local update_cases = {
        { text = "You are running the latest version", status = 200 },
        { text = "Please check your internet connection", status = 503 },
        { text = "Failed to check for updates (timed out)", timeout = true },
    }
    local function testUpdateCheck(index)
        local case = update_cases[index]
        if not case then
            done(true)
            return
        end
        local updater = require("koassistant_update_checker")
        local http = require("socket.http")
        local original_request = http.request
        local json = require("json")
        local response = json.encode({ 1, {
            tag_name = updater.getCurrentVersion(),
            body = ("A block of release notes."):rep(9000),
        } })
        http.request = function(request)
            if case.timeout then ffiutil.usleep(5000000) end
            for offset = 1, #response, 4096 do
                assert(request.sink(response:sub(offset, offset + 4095)))
            end
            assert(request.sink(nil))
            return 1, case.status, {}, "Release check"
        end
        shorten_update_timeout = case.timeout
        updater_watchdog = nil
        local ok, err = pcall(updater.checkForUpdates, false)
        http.request = original_request
        if not ok then
            done(false, err)
            return
        end
        local attempts = 0
        local function check()
            local result = UIManager:getTopmostVisibleWidget()
            local text = result.text or ""
            if text == "Checking for updates..." and attempts < 120 then
                attempts = attempts + 1
                UIManager:scheduleIn(0.02, check)
                return
            end
            if not text:find(case.text, 1, true) or not updater_watchdog then
                done(false, "Unexpected update check result: " .. text)
                return
            end
            for _, queued in ipairs(UIManager._task_queue) do
                if queued.action == updater_watchdog then
                    done(false, "Update check left the timeout queued")
                    return
                end
            end
            UIManager:close(result)
            assertReaped(function() testUpdateCheck(index + 1) end)
        end
        UIManager:scheduleIn(0.02, check)
    end

    local nonstream_cases = {
        { body = '{"message":{"content":"X-NON-200-STATUS: is literal text"}}',
            content = "X-NON-200-STATUS: is literal text" },
        { body = "1", status = 400, error = "Error 400: Bad Request" },
        { body = '{"error":"provider rejected it"}', status = 400, error = "provider rejected it" },
        { body = '{"message":1}', error = "Failed to parse the AI response" },
        { disconnect = true, error = "Connection error: disconnected" },
        { cancel = true, error = "Request cancelled by user." },
    }
    local function testNonStreaming(index)
        local case = nonstream_cases[index]
        if not case then
            testUpdateCheck(1)
            return
        end

        local query = require("koassistant_gpt_query")
        local http = require("socket.http")
        local original_request = http.request
        -- The child inherits this HTTP fixture at fork. The real provider, query,
        -- pipe transport and dialog continue to run through their normal paths.
        http.request = function(request)
            if case.cancel then ffiutil.usleep(5000000) end
            if case.disconnect then return nil, "disconnected" end
            request.sink(case.body)
            request.sink(nil)
            return 1, case.status or 200, {}, case.status and "HTTP/1.1 400 Bad Request" or "HTTP/1.1 200 OK"
        end
        local completed = false
        local query_ok, result = pcall(query.query, { { role = "user", content = "fixture" } }, {
            provider = "ollama",
            features = { enable_streaming = false },
        }, function(ok, content, err)
            local success, problem = xpcall(function()
                assert(not completed, "Non-streaming query completed twice")
                completed = true
                assert(ok == (case.content ~= nil) and content == case.content and err == case.error,
                    ("Non-streaming case %d got %s, %q, %q"):format(index, tostring(ok), content or "", err or ""))
                assert(UIManager:getTopmostVisibleWidget() == reader, "Non-streaming dialog still open")
                assertReaped(function() testNonStreaming(index + 1) end)
            end, debug.traceback)
            if not success then done(false, problem) end
        end)
        http.request = original_request
        if not query_ok or not query.isStreamingInProgress(result) then
            done(false, "Could not start non-streaming query fixture: " .. tostring(result))
        elseif case.cancel then
            local dialog = UIManager:getTopmostVisibleWidget()
            UIManager:close(dialog)
        end
    end

    local function step(index)
        local case = cases[index]
        if not case then
            testNonStreaming(1)
            return
        end
        local completed = false
        tasks = {}
        StreamHandler:new():showStreamDialog(function(_, fd)
            if case.cancel ~= "waiting" then writeResponse(fd, case.response) end
            -- Stop kills the child. Keep the stream open while SDL repaints or rotates,
            -- with a watchdog so a broken cancellation cannot leave the fixture running.
            if case.cancel then ffiutil.usleep(5000000) end
        end, "Fixture", "Fixture", {
            poll_interval_ms = 25,
            display_interval_ms = 500,
            stream_auto_scroll = not case.manual_scroll,
            large_stream_dialog = not case.manual_scroll,
        }, function(ok, text, err, reasoning, _, partial, stopped)
            local success, problem = xpcall(function()
                assert(not completed, "Stream callback ran twice")
                completed = true
                assert(ok == (case.content ~= nil) and text == case.content and err == case.error,
                    ("Stream case %d got %s, %q, %q"):format(index, tostring(ok), text or "", err or ""))
                assert(reasoning == case.reasoning, "Wrong streamed reasoning")
                assert(partial == case.partial and (stopped == true) == (case.cancel ~= nil),
                    "Wrong partial response state")
                assert(not _G.KOAssistantStreaming, "Stream still marked active")
                assert(UIManager:getTopmostVisibleWidget() == reader, "Stream dialog still open")
                local retained = 0
                for _, queued in ipairs(UIManager._task_queue) do
                    local delay = tasks[queued.action]
                    if delay then retained = retained + 1 end
                    assert(not delay, ("Stream case %d retained a %.3fs callback after close"):format(index, delay or 0))
                end
                assertReaped(function()
                    if os.getenv("KINDLE_ASSISTANT_FLOW_EVIDENCE") == "1" then
                        local file = assert(io.open(output .. "/assistant-stream-events.jsonl", "a"))
                        assert(file:write(require("json").encode({
                            index = index, ok = ok, text = text or "", error = err or "",
                            reasoning = reasoning or "", partial = partial or "", stopped = stopped == true,
                            active = not not _G.KOAssistantStreaming, callbacks = retained,
                            returned_to_book = UIManager:getTopmostVisibleWidget() == reader,
                        }), "\n"))
                        file:close()
                    end
                    if not case.close_dialog then
                        step(index + 1)
                        return
                    end
                    UIManager:scheduleIn(0.1, function()
                        local popup = UIManager:getTopmostVisibleWidget()
                        if popup.title ~= "KOAssistant Update Available" then
                            done(false, "Closing a stream left the update popup deferred")
                            return
                        end
                        UIManager:close(popup)
                        step(index + 1)
                    end)
                end)
            end, debug.traceback)
            if not success then done(false, problem) end
        end)
        if case.cancel then
            local retries = 0
            local original_rotation
            local original_width, original_height
            local dialog
            local function stop()
                if completed then return end
                if case.cancel == "content" then
                    dialog = dialog or UIManager:getTopmostVisibleWidget()
                    if not dialog:getInputText():find(case.partial, 1, true) then
                        retries = retries + 1
                        if retries == 120 then
                            done(false, "Stream fixture did not render its answer")
                            return
                        end
                        UIManager:scheduleIn(0.02, stop)
                        return
                    end
                end
                local success, problem = xpcall(function()
                    dialog = dialog or UIManager:getTopmostVisibleWidget()
                    UIManager:forceRePaint()
                    local screen = Device.screen
                    if case.rotate and not original_rotation then
                        original_rotation = screen:getRotationMode()
                        original_width, original_height = screen:getWidth(), screen:getHeight()
                        UIManager:broadcastEvent(Event:new("SetRotationMode", (original_rotation + 1) % 4))
                        assert(screen:getWidth() ~= original_width, "Screen did not rotate")
                        UIManager:nextTick(stop)
                        return
                    end
                    if case.rotate then
                        assert(UIManager:isWidgetShown(dialog) and _G.KOAssistantStreaming, "Rotation interrupted the stream")
                        local frame = dialog.dialog_frame.dimen
                        assert(frame.w <= screen:getWidth() and frame.h <= screen:getHeight(),
                            ("Stream frame %dx%d retained its %dx%d layout after rotation to %dx%d"):format(
                                frame.w, frame.h, original_width, original_height, screen:getWidth(), screen:getHeight()))
                        screen:shot(output .. "/stream-actions-rotated.png")
                    end
                    local minimum = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
                    local function tap(button)
                        local box = button.dimen
                        assert(box.x >= 0 and box.y >= 0 and box.w >= minimum and box.h >= minimum
                            and box.x + box.w <= screen:getWidth() and box.y + box.h <= screen:getHeight(),
                            "Stream action is too small or extends off screen")
                        UIManager:sendEvent(Event:new("Gesture", {
                            ges = "tap", pos = Geom:new{
                                x = box.x + math.floor(box.w / 2), y = box.y + 2,
                            }, time = time.now(),
                        }))
                    end
                    if case.cancel == "waiting" then screen:shot(output .. "/stream-actions.png") end
                    if case.manual_scroll then
                        local toggle = dialog.button_table:getButtonById("scroll_control")
                        screen:shot(output .. "/stream-actions-compact.png")
                        assert(toggle.text == "Jump to latest" and not toggle.did_truncation_tweaks,
                            "Auto-scroll label needed font reduction or wrapping")
                        tap(toggle)
                        assert(toggle.text == "Autoscroll ON")
                        UIManager:forceRePaint()
                        screen:shot(output .. "/stream-manual-latest.png")
                        local dbg = require("dbg")
                        local refresh_log = assert(io.open(output .. "/stream-manual-refresh.tsv", "w"))
                        refresh_log:write("swipe\tmode\tx\ty\tw\th\n")
                        local cycle_log
                        local function swipe(number)
                            -- Jump to latest can rebuild the inner scroll widget.
                            local widget = dialog._input_widget.text_widget
                            local box = widget.dimen
                            local before = UIManager.refresh_count
                            local avoid = G_reader_settings:isTrue("avoid_flashing_ui")
                            if cycle_log then assert(not UIManager.refresh_counted, "Pending refresh before swipe") end
                            local count = 0
                            local old_verbose_log = dbg.v
                            function dbg:v(message, update, ...)
                                if message == "triggering refresh" then
                                    local region = update.region
                                    refresh_log:write(("%d\t%s\t%d\t%d\t%d\t%d\n"):format(
                                        number, update.mode, region.x, region.y, region.w, region.h))
                                    count = count + 1
                                end
                                return old_verbose_log(self, message, update, ...)
                            end
                            local paint_ok, paint_err = pcall(function()
                                local at_line = widget.text_widget.virtual_line_num
                                UIManager:sendEvent(Event:new("Gesture", {
                                    ges = "swipe", direction = "south", distance = math.floor(box.h / 2),
                                    pos = Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 4) },
                                    time = time.now(),
                                }))
                                assert(widget.text_widget.virtual_line_num < at_line
                                    and toggle.text == "Jump to latest", "Swipe " .. number .. " did not move up in manual mode")
                                UIManager:forceRePaint()
                            end)
                            dbg.v = old_verbose_log
                            refresh_log:flush()
                            assert(paint_ok, paint_err)
                            assert(count > 0, "Stream scroll did not refresh the screen")
                            if cycle_log then
                                assert(not UIManager.refresh_counted, "Swipe left a pending refresh")
                                cycle_log:write(number, "\t", tostring(avoid), "\t", UIManager.FULL_REFRESH_COUNT,
                                    "\t", before, "\t", UIManager.refresh_count, "\n")
                            end
                        end
                        local previous_count = UIManager.refresh_count
                        local previous_avoid = G_reader_settings:readSetting("avoid_flashing_ui")
                        local scroll_ok, scroll_err = pcall(function()
                            if os.getenv("KINDLE_ORIGINAL_STREAM") then
                                cycle_log = assert(io.open(output .. "/stream-manual-cycle.tsv", "w"))
                                cycle_log:write("swipe\tavoid_flashing_ui\tlimit\tbefore\tafter\n")
                            end
                            -- Keep the original two swipes for the shared assistant fixture.
                            UIManager.refresh_count = 0
                            swipe(1)
                            swipe(2)
                            screen:shot(output .. "/stream-manual-scrolled.png")
                            if cycle_log then
                                -- Replay from the same last line, just before a regional partial
                                -- refresh would be promoted to flashui by UIManager.
                                for i, avoid in ipairs({ false, true }) do
                                    tap(toggle)
                                    assert(toggle.text == "Autoscroll ON")
                                    UIManager:forceRePaint()
                                    G_reader_settings:saveSetting("avoid_flashing_ui", avoid)
                                    UIManager.refresh_count = UIManager.FULL_REFRESH_COUNT - 2
                                    swipe(2 * i + 1)
                                    swipe(2 * i + 2)
                                    screen:shot(output .. (avoid and "/stream-avoid.png" or "/stream-threshold.png"))
                                end
                            end
                        end)
                        UIManager.refresh_count = previous_count
                        if cycle_log then
                            G_reader_settings:saveSetting("avoid_flashing_ui", previous_avoid)
                            cycle_log:close()
                        end
                        refresh_log:close()
                        assert(scroll_ok, scroll_err)
                    end
                    local stop = dialog.button_table:getButtonById("close")
                    assert(stop.text == "Stop" and not stop.did_truncation_tweaks)
                    local row = dialog.button_table.buttons_layout[1]
                    assert(#row == 4)
                    for _, button in ipairs(row) do
                        assert(button.dimen.w >= minimum and button.dimen.h >= minimum)
                    end
                    if case.close_dialog then
                        local updater = require("koassistant_update_checker")
                        updater.pending_update = {
                            current_version = updater.getCurrentVersion(),
                            latest_version = "99.0.0",
                            release_notes = "Local update fixture",
                            download_url = "https://example.invalid",
                        }
                        UIManager:close(dialog)
                    else
                        tap(stop)
                    end
                    if case.rotate then
                        UIManager:broadcastEvent(Event:new("SetRotationMode", original_rotation))
                    end
                end, debug.traceback)
                if not success then done(false, problem) end
            end
            UIManager:scheduleIn(0.05, stop)
        end
    end
    step(1)
end
