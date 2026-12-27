local _ = require("koassistant_gettext")
local MessageHistory = require("koassistant_message_history")
local logger = require("logger")

-- One in-flight turn per history. The request gets a snapshot, and only a
-- non-empty successful response commits both messages to the live history.
return function(history, config, saveContinuedChat, transport, buildDebugInfo)
    -- addMessage now accepts an optional callback for async streaming
    -- @param message string: The user's message
    -- @param is_context boolean: Whether this is a context message (hidden from display)
    -- @param on_complete function: Optional callback(success, answer, error) for streaming
    -- @return answer string (non-streaming) or nil (streaming - result via callback)
    local function addMessage(message, is_context, on_complete)
        if not message or message == "" then
            logger.warn("KOAssistant: addMessage called with empty message")
            if on_complete then on_complete(false, nil, "Empty message") end
            return nil
        end

        if history._pending_reply then return end
        history._pending_reply = true
        local messages = {}
        for i, existing in ipairs(history:getMessages()) do messages[i] = existing end
        messages[#messages + 1] = { role = MessageHistory.ROLES.USER, content = message }
        local answer_result = transport.query(messages, config, function(success, answer, err, reasoning, web_search_used)
            history._pending_reply = nil
            logger.info("KOAssistant: queryChatGPT callback - success: " .. tostring(success) .. ", answer length: " .. tostring(answer and #answer or 0) .. ", err: " .. tostring(err))
            -- Only save if we got a non-empty answer
            if success and answer and answer ~= "" then
                history:addUserMessage(message, is_context)
                -- Reasoning only passed for non-streaming responses when model actually used it
                history:addAssistantMessage(answer, history:getModel() or (config and config.model), reasoning, buildDebugInfo(config), web_search_used)

                -- Auto-save continued chats
                if config.features.auto_save_all_chats or (config.features.auto_save_chats ~= false) then
                    if not saveContinuedChat() then
                        logger.warn("KOAssistant: Failed to save updated chat")
                    end
                end
            elseif success and (not answer or answer == "") then
                -- Streaming returned success but empty content - treat as error
                logger.warn("KOAssistant: Got success but empty answer, treating as error")
                success = false
                err = err or _("No response received from AI")
            end
            -- Call the completion callback
            if on_complete then on_complete(success, answer, err) end
        end)

        -- For non-streaming, return the result directly
        if not transport.isStreamingInProgress(answer_result) then
            return answer_result
        end
        return nil -- Streaming will update via callback
    end
    return addMessage
end
