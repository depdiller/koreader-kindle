local controls = ...
local Device = controls.Device
local Event = controls.Event
local UIManager = controls.UIManager
local observe = controls.observe

return function(reader, output, finish)
    local Dialogs = require("koassistant_dialogs")
    local launch = Dialogs.launchArtifactChat
    local screen = Device.screen
    local original_rotation = screen:getRotationMode()
    local original_width = screen:getWidth()
    local query_index, original_query
    local index = 1
    while true do
        local name, value = debug.getupvalue(launch, index)
        if not name then break end
        if name == "queryChatGPT" then
            query_index, original_query = index, value
            break
        end
        index = index + 1
    end

    local function run(action)
        local ok, err = xpcall(action, debug.traceback)
        if not ok then
            if query_index then debug.setupvalue(launch, query_index, original_query) end
            finish(false, err)
        end
    end

    run(function()
        assert(query_index, "Could not install the local reply fixture")
        local pending, calls
        calls = 0
        debug.setupvalue(launch, query_index, function(messages, _, callback)
            calls = calls + 1
            if calls == 1 then
                callback(true, "Original answer before rotation.")
            else
                assert(not pending, "More than one request was submitted")
                local sent = messages[#messages].content
                assert(sent:find("Nearby text:\nNearby evidence for Reply.", 1, true),
                    "Reply did not send the applied nearby text")
                pending = callback
            end
        end)
        launch("Original question", "An artifact.", "Fixture", reader,
            { features = { auto_save_all_chats = false, _compose_nearby_text = "Nearby evidence for Reply." } },
            reader.koassistant)
        local original = assert(_G.ActiveChatViewer)
        original.original_highlighted_text = "Original passage for Reply."
        original:askAnotherQuestion()
        local compose = assert(original._reply_dialog)
        compose:setInputText("Single reply during rotation", true)
        original:showAttachedPassage(compose, true)
        local options = UIManager:getTopmostVisibleWidget()
        options.button_table:getButtonById("nearby_text").callback()
        assert(not original.include_reply_nearby)
        UIManager:broadcastEvent(Event:new("SetRotationMode", (original_rotation + 1) % 4))
        assert(screen:getWidth() ~= original_width, "Screen did not rotate")

        UIManager:scheduleIn(0.3, function()
            run(function()
                local rotated = assert(_G.ActiveChatViewer)
                local reopened_options = UIManager:getTopmostVisibleWidget()
                assert(reopened_options.title == options.title and reopened_options ~= options,
                    "Rotation discarded the unconfirmed Reply options")
                assert(not rotated.include_reply_nearby and not UIManager:isWidgetShown(options))
                assert(reopened_options.button_table:getButtonById("nearby_text").text == "Nearby text: included")
                reopened_options.button_table:getButtonById("apply").callback()
                assert(rotated.include_reply_nearby and not original.include_reply_nearby,
                    "Apply updated the old Reply owner")
                local reopened = assert(rotated._reply_dialog)
                assert(reopened:getInputText() == "Single reply during rotation" and reopened:isKeyboardVisible())
                observe(output, "rotation-draft", {
                    draft = reopened:getInputText(), keyboard = reopened:isKeyboardVisible(),
                    nearby = rotated.include_reply_nearby,
                })
                reopened.button_table:getButtonById("send").callback()
                assert(pending, "Reply did not reach the local request fixture")

                UIManager:broadcastEvent(Event:new("SetRotationMode", original_rotation))
                local complete = pending
                pending = nil
                complete(true, "Reply arrived while rotating.")
                debug.setupvalue(launch, query_index, original_query)
                UIManager:scheduleIn(0.3, function()
                    run(function()
                        local restored = assert(_G.ActiveChatViewer)
                        assert(restored ~= rotated and UIManager:isWidgetShown(restored), "Chat did not reflow")
                        assert(restored._message_history:getAssistantTurnCount() == 2, "Reply was lost from history")
                        assert(restored.text:find("Reply arrived while rotating.", 1, true),
                            "Reply saved in history is missing from the rotated viewer")
                        assert(not restored.reply_draft, "Sent draft reappeared after rotation")
                        assert(restored.include_reply_nearby, "Rotation lost the applied Reply setting")
                        assert(calls == 2, "A rotation submitted a duplicate request")
                        observe(output, "rotation-reply", {
                            answer = restored.text, requests = calls,
                            turns = restored._message_history:getAssistantTurnCount(),
                            draft = restored.reply_draft or "",
                        })
                        screen:shot(output .. "/chat-reply-rotated.png")
                        restored:showReplyFailure("Test failure before rotation", "Part of a reply.")
                        local previous_failure = UIManager:getTopmostVisibleWidget()
                        UIManager:broadcastEvent(Event:new("SetRotationMode", (original_rotation + 1) % 4))
                        UIManager:scheduleIn(0.3, function()
                            run(function()
                                local chat = assert(_G.ActiveChatViewer)
                                local failure = UIManager:getTopmostVisibleWidget()
                                assert(not UIManager:isWidgetShown(previous_failure)
                                    and failure.text == "Test failure before rotation\n\nPart of a reply.",
                                    "Partial answer did not follow its rotated Chat")
                                UIManager:close(chat)
                                assert(not UIManager:isWidgetShown(failure), "Rotated Chat left its partial answer open")
                                UIManager:broadcastEvent(Event:new("SetRotationMode", original_rotation))
                                finish(true)
                            end)
                        end)
                    end)
                end)
            end)
        end)
    end)
end
