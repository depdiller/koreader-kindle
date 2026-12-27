local controls = ...
local UIManager = controls.UIManager

return function(reader, finish)
    local Dialogs = require("koassistant_dialogs")
    local questions = { "Delayed success?", "Delayed error?", "Current question?" }
    local requests = {}
    local restore = controls.replaceQuery(function(messages, _, callback)
        requests[#requests + 1] = { question = messages[#messages].content, respond = callback }
        return { _streaming = true }
    end)

    local function verifyAnswers()
        requests[3].respond(true, "Current answer.")
        UIManager:forceRePaint()
        local owner = assert(_G.ActiveChatViewer, "Send did not open the current answer")
        local text = owner.text
        assert(text:find("Current answer.", 1, true), "Send opened the wrong answer")
        local function checkOwner()
            UIManager:forceRePaint()
            assert(_G.ActiveChatViewer == owner and UIManager:isWidgetShown(owner)
                and UIManager:getTopmostVisibleWidget() == owner and owner.text == text
                and owner.original_history.source_input == questions[3]
                and owner.original_history:getAssistantTurnCount() == 1,
                "A late Send result replaced, covered or changed the current answer")
        end
        checkOwner()
        requests[1].respond(true, "Obsolete answer.")
        checkOwner()
        requests[2].respond(false, nil, "Obsolete connection failure")
        checkOwner()
        UIManager:close(owner)
        UIManager:forceRePaint()
        assert(not _G.ActiveChatViewer and UIManager:getTopmostVisibleWidget() == reader,
            "Closing the current answer exposed a stale window")
        print("ASSISTANT_COMPOSER_OWNERSHIP_OK")
    end

    local function step(index)
        local ok, err = xpcall(function()
            assert(#requests == index - 1, "Expected exactly one provider request per Send")
            if index > 1 then
                assert(requests[index - 1].question:find(questions[index - 1], 1, true))
            end
            if index > #questions then return verifyAnswers() end
            local composer = Dialogs.showChatGPTDialog(reader, "Selected passage.", {
                features = { auto_save_all_chats = false },
            }, nil, reader.koassistant)
            composer:setInputText(questions[index], true)
            UIManager:forceRePaint()
            controls.tapButton(assert(composer.button_table:getButtonById("send")))
            assert(not UIManager:isWidgetShown(composer), "Ordinary Send did not dismiss the composer")
        end, debug.traceback)
        if not ok or index > #questions then
            restore()
            return finish(ok, err)
        end
        -- Allow the real deferred Send task to reach the provider before opening the next composer.
        UIManager:scheduleIn(0.2, function() step(index + 1) end)
    end
    step(1)
end
