local controls = ...
local Event = controls.Event
local Geom = controls.Geom
local UIManager = controls.UIManager
local time = controls.time
local tapButton = controls.tapButton
local top = controls.top
local layout = controls.layout

return function(reader, probe, finish)
    -- The repaired stale viewer emits fewer partials. Start this independent
    -- stream sequence at the same point of the periodic reader refresh cycle.
    UIManager.refresh_count = 0
    local ffiutil = require("ffi/util")
    local body = ("A streamed line of the fixture.\n"):rep(140) .. "Last streamed line."
    local response = "data: " .. require("json").encode({
        choices = { { delta = { content = body } } },
    }) .. "\n\n"
    local function guarded(action)
        return function(...)
            local ok, err = xpcall(action, debug.traceback, ...)
            if not ok then finish(false, err) end
        end
    end
    local function step(index)
        local cases = {
            { "OpenAI", response, "Request cancelled by user.", body, "stopped" },
            { "OpenAI", 'data: {"error":{"message":"Rate limited"}}\n\n', "Rate limited", nil, "sse-error" },
            { "Ollama", '{"error":"Model unavailable"}', "Model unavailable", nil, "ndjson-error" },
            { "OpenAI", 'X-NON-200-STATUS:Connection error: disconnected', "Connection error: disconnected", nil, "transport-error" },
            { "OpenAI", 'data: {"choices":[{"delta":{"content":"Partial"}}]}\n\ndata: {"choices":1}\n\n',
                "Failed to parse the AI response", "Partial", "parse-error" },
        }
        local case = cases[index]
        if not case then finish(true) return end
        local manual = index == 1
        require("stream_handler"):new():showStreamDialog(function(_, fd)
            ffiutil.writeToFD(fd, case[2], true)
            if manual then ffiutil.usleep(8000000) end
        end, case[1], "Fixture", {
            poll_interval_ms = 25, display_interval_ms = 500, stream_auto_scroll = false,
            large_stream_dialog = false,
        }, guarded(function(ok, _, err, _, _, partial, stopped)
            assert(not ok and err == case[3] and partial == case[4] and (stopped == true) == manual, tostring(err))
            assert(not _G.KOAssistantStreaming and top() == reader)
            local viewer = require("koassistant_chatgptviewer"):new{
                title = "Chat", text = "Previous response.", onAskQuestion = function() end,
            }
            UIManager:show(viewer)
            viewer:showReplyFailure(err, partial, stopped)
            local failure = top()
            assert(failure ~= viewer and (partial and failure.text or failure.title):find(partial or err, 1, true))
            probe("assistant.stream/waiting-streaming-stop-error", case[5], failure.title:gsub("%c", " ") .. "|" .. err)
            UIManager:close(viewer)
            assert(top() == reader)
            UIManager:nextTick(guarded(function() step(index + 1) end))
        end))
        if not manual then return end
        local dialog = top()
        local stop = dialog.button_table:getButtonById("close")
        assert(stop.text == "Stop" and _G.KOAssistantStreaming)
        probe("assistant.stream/waiting-streaming-stop-error", "waiting", layout(dialog))
        local poll, retries
        retries = 0
        poll = guarded(function()
            if not dialog:getInputText():find("Last streamed line.", 1, true) then
                retries = retries + 1
                assert(retries < 150, "Stream did not render")
                UIManager:scheduleIn(0.02, poll)
                return
            end
            local toggle = dialog.button_table:getButtonById("scroll_control")
            assert(toggle.text == "Jump to latest" and not toggle.did_truncation_tweaks)
            probe("assistant.stream/waiting-streaming-stop-error", "streaming", layout(dialog))
            tapButton(toggle)
            local widget = dialog._input_widget.text_widget
            local line = widget.text_widget.virtual_line_num
            assert(line > 1 and toggle.text == "Autoscroll ON")
            probe("assistant.stream/scroll-and-autoscroll", "latest", layout(dialog))
            local box = widget.dimen
            UIManager:sendEvent(Event:new("Gesture", {
                ges = "swipe", direction = "south", distance = math.floor(box.h / 2),
                pos = Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 4) },
                time = time.now(),
            }))
            assert(widget.text_widget.virtual_line_num < line and toggle.text == "Jump to latest")
            probe("assistant.stream/scroll-and-autoscroll", "manual", layout(dialog))
            tapButton(stop)
        end)
        UIManager:scheduleIn(0.02, poll)
    end
    step(1)
end
