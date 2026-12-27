local Saved = {}

-- Create a new instance from saved messages
-- @param messages array The saved messages
-- @param model string The model name
-- @param chat_id string The chat ID
-- @param prompt_action string The action that created this chat
-- @param launch_context table Launch context for general chats from a book
-- @param chat_metadata table Additional chat-level metadata (cache info, truncation info)
function Saved:fromSavedMessages(messages, model, chat_id, prompt_action, launch_context, chat_metadata)
    local history = self:new()

    -- Clear any default messages
    history.messages = {}

    -- Add all saved messages
    if messages and #messages > 0 then
        for _, msg in ipairs(messages) do
            table.insert(history.messages, msg)
        end
    end

    -- Set the model if provided
    if model then
        history.model = model
    end

    -- Set the chat ID if provided
    if chat_id then
        history.chat_id = chat_id
    end

    -- Set the prompt action if provided
    if prompt_action then
        history.prompt_action = prompt_action
    end

    -- Set the launch context if provided (for general chats launched from a book)
    if launch_context then
        history.launch_context = launch_context
    end

    -- Restore chat-level metadata (cache info, truncation info)
    if chat_metadata then
        -- Cache continuation info (for "Updated from X% cache" notice)
        if chat_metadata.used_cache then
            history.used_cache = chat_metadata.used_cache
            history.cached_progress = chat_metadata.cached_progress
            history.cache_action_id = chat_metadata.cache_action_id
        end
        -- Book text truncation info
        if chat_metadata.book_text_truncated then
            history.book_text_truncated = chat_metadata.book_text_truncated
            history.book_text_coverage_start = chat_metadata.book_text_coverage_start
            history.book_text_coverage_end = chat_metadata.book_text_coverage_end
        end
        -- Unavailable data info
        if chat_metadata.unavailable_data then
            history.unavailable_data = chat_metadata.unavailable_data
        end
    end

    return history
end

return Saved
