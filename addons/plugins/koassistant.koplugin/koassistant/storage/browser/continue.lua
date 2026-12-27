local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local _ = require("koassistant_gettext")
local MessageHistory = require("koassistant_message_history")
local GptQuery = require("koassistant_gpt_query")
local ConfigHelper = require("koassistant_config_helper")
local logger = require("logger")

local safeClose = require("koassistant.storage.browser.close")
local reply = require("koassistant.storage.browser.reply")
local showViewer = require("koassistant.storage.browser.viewer")

local Continue = {}

local function buildDebugInfo(config)
    return ConfigHelper:buildDebugInfo(config)
end

function Continue:continueChat(ui, document_path, chat, chat_history_manager, config, on_list_changed)
    if not chat or not chat.id then
        UIManager:show(InfoMessage:new{
            text = _("Error: Cannot load chat data."),
            timeout = 2,
        })
        return
    end

    -- IMPORTANT: Always reload chat from disk to ensure we have the latest version
    -- This is critical to prevent data loss from stale cached data
    local fresh_chat = chat_history_manager:getChatById(document_path, chat.id)
    if fresh_chat then
        logger.info("continueChat: Using fresh chat data with " .. #(fresh_chat.messages or {}) .. " messages")
        chat = fresh_chat
    else
        logger.warn("continueChat: Could not reload chat from disk, using provided data")
    end

    -- Track this as the last opened chat
    chat_history_manager:setLastOpenedChat(document_path, chat.id)

    -- Close any existing chat viewer
    safeClose(self.current_chat_viewer)
    self.current_chat_viewer = nil

    config = config or {}
    config.features = config.features or {}
    config.document_path = document_path  -- Needed for notebook save
    if document_path == "__MULTI_BOOK_CHATS__" then
        config.features.is_multi_book_context = true
        config.features.books_info = chat.metadata and chat.metadata.books_info
    end

    -- Restore system prompt metadata for debug display (if available from saved chat)
    if chat.system_metadata then
        config.system = chat.system_metadata
    end

    -- Build chat_metadata for restoring cache/truncation notices
    local chat_metadata = nil
    if chat.used_cache or chat.book_text_truncated or chat.unavailable_data then
        chat_metadata = {
            used_cache = chat.used_cache,
            cached_progress = chat.cached_progress,
            cache_action_id = chat.cache_action_id,
            book_text_truncated = chat.book_text_truncated,
            book_text_coverage_start = chat.book_text_coverage_start,
            book_text_coverage_end = chat.book_text_coverage_end,
            unavailable_data = chat.unavailable_data,
        }
    end

    local history
    local ok, err = pcall(function()
        history = MessageHistory:fromSavedMessages(chat.messages, chat.model, chat.id, chat.prompt_action, chat.launch_context, chat_metadata)
    end)

    if ok and history then
        history.created_at = chat.timestamp
    end

    if not ok or not history then
        logger.warn("Failed to load message history: " .. (err or "unknown error"))
        UIManager:show(InfoMessage:new{
            text = _("Error: Failed to load chat messages."),
            timeout = 2,
        })
        return
    end

    local function saveContinuedChat()
        local current = chat_history_manager:getChatById(document_path, chat.id) or chat
        if not chat_history_manager:useDocSettingsStorage() then
            local metadata = { id = current.id }
            for key, value in pairs(current.metadata or {}) do metadata[key] = value end
            return chat_history_manager:saveChat(document_path, current.title, history, metadata)
        end

        local updated = {}
        for key, value in pairs(current) do updated[key] = value end
        updated.timestamp = os.time()
        updated.messages = history:getMessages()
        updated.model = history:getModel()
        updated.prompt_action = history.prompt_action
        if document_path == "__GENERAL_CHATS__" then
            return chat_history_manager:saveGeneralChat(updated)
        elseif document_path == "__MULTI_BOOK_CHATS__" then
            return chat_history_manager:saveMultiBookChat(updated)
        end
        return chat_history_manager:saveChatToDocSettings(ui, updated)
    end

    local addMessage = reply(history, config, saveContinuedChat, GptQuery, buildDebugInfo)
    showViewer(self, ui, document_path, chat, chat_history_manager, config, on_list_changed,
        history, saveContinuedChat, addMessage)
end

return Continue
