local controls = ...
local ffiutil = controls.ffiutil
local UIManager = controls.UIManager
local Device = controls.Device
local Event = controls.Event
local Geom = controls.Geom
local time = controls.time
local writeResponse = controls.writeResponse

return function(session)
    local reader = session.reader
    local output = session.output
    local StreamHandler = session.StreamHandler
    local cases = session.cases
    local queue = session.queue
    local assertReaped = session.assertReaped
    local done = session.done
    local testNonStreaming = session.testNonStreaming
    local checkScroll = session.checkScroll

    local function step(index)
        local case = cases[index]
        if not case then
            testNonStreaming(1)
            return
        end
        local completed = false
        local tasks = {}
        queue.tasks = tasks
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
                -- A missing trace must never look like a clean shutdown.
                local poll, animation
                for action, delay in pairs(tasks) do
                    if delay == 0.025 then poll = action end
                    if delay == 0.4 then animation = action end
                end
                assert(poll and animation and poll ~= animation,
                    ("Stream case %d missed the polling or animation callback"):format(index))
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
                        checkScroll(dialog, screen, tap, output)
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
