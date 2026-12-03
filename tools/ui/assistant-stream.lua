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
    local long_text = ("A streamed line of the fixture.\n"):rep(55) .. "Last streamed line."
    local long_response = "data: " .. require("json").encode({
        choices = { { delta = { content = long_text } } },
    }) .. "\n\n"
    local cases = {
        { response = body .. '\n\ndata: [DONE]\n\n', content = "fixture" },
        { response = body, content = "fixture" },
        { response = ndjson_body, content = "fixture" },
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
    function UIManager:scheduleIn(seconds, action, ...)
        local source = debug.getinfo(action, "S").source
        if source:match("/stream_handler%.lua$") and seconds ~= 0.1 then
            -- The 0.1s child reaper is allowed to outlive the dialog.
            tasks[action] = seconds
        end
        return scheduleIn(self, seconds, action, ...)
    end
    local function done(ok, error)
        UIManager.scheduleIn = scheduleIn
        finish(ok, error)
    end
    local function step(index)
        local case = cases[index]
        if not case then
            done(true)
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
        }, function(ok, text, err, _, _, partial, stopped)
            local success, problem = xpcall(function()
                assert(not completed, "Stream callback ran twice")
                completed = true
                assert(ok == (case.content ~= nil) and text == case.content and err == case.error,
                    ("Stream case %d got %s, %q, %q"):format(index, tostring(ok), text or "", err or ""))
                assert(partial == case.partial and (stopped == true) == (case.cancel ~= nil),
                    "Wrong partial response state")
                assert(not _G.KOAssistantStreaming, "Stream still marked active")
                assert(UIManager:getTopmostVisibleWidget() == reader, "Stream dialog still open")
                for _, queued in ipairs(UIManager._task_queue) do
                    local delay = tasks[queued.action]
                    assert(not delay, ("Stream case %d retained a %.3fs callback after close"):format(index, delay or 0))
                end
                local pid = tostring(ffi.C.getpid())
                UIManager:scheduleIn(0.25, function()
                    local children = assert(io.open("/proc/self/task/" .. pid .. "/children"))
                    local remaining = children:read("*a")
                    children:close()
                    if remaining ~= "" then
                        done(false, "Stream subprocess was not reaped")
                    else
                        step(index + 1)
                    end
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
                        local widget = dialog._input_widget.text_widget
                        local box = widget.dimen
                        local at_line = widget.text_widget.virtual_line_num
                        UIManager:sendEvent(Event:new("Gesture", {
                            ges = "swipe", direction = "south", distance = math.floor(box.h / 2),
                            pos = Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 4) },
                            time = time.now(),
                        }))
                        assert(widget.text_widget.virtual_line_num < at_line
                            and toggle.text == "Jump to latest", "Swipe did not pause autoscroll and move up")
                        UIManager:forceRePaint()
                    end
                    local stop = dialog.button_table:getButtonById("close")
                    assert(stop.text == "Stop" and not stop.did_truncation_tweaks)
                    local row = dialog.button_table.buttons_layout[1]
                    assert(#row == 4)
                    for _, button in ipairs(row) do
                        assert(button.dimen.w >= minimum and button.dimen.h >= minimum)
                    end
                    if case.close_dialog then UIManager:close(dialog) else tap(stop) end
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
