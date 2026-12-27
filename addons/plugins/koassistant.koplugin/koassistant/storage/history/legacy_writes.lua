local FileStorage = require("koassistant_file_storage")
local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

local Write = require("koassistant.storage.history.writes")

local LegacyWrites = {}

-- Save a chat session
function LegacyWrites:saveChat(document_path, chat_title, message_history, metadata)
    if not document_path or not message_history then
        logger.warn("Cannot save chat: missing document path or message history")
        return false
    end

    local doc_dir = self:getDocumentChatDir(document_path, true)
    if not doc_dir then
        logger.warn("Cannot create document directory for chat history")
        return false
    end

    -- Generate a chat ID if not provided in metadata
    local chat_id = (metadata and metadata.id) or self:generateChatId()

    -- Create chat data structure
    local chat_data = {
        id = chat_id,
        title = chat_title or "Conversation",
        document_path = document_path,
        timestamp = os.time(),
        messages = message_history:getMessages(),
        model = message_history:getModel(),
        metadata = metadata or {},
        -- Store book metadata at top level for easier access
        book_title = metadata and metadata.book_title or nil,
        book_author = metadata and metadata.book_author or nil,
        -- Store prompt action for continued chats
        prompt_action = message_history.prompt_action or nil,
        -- Store launch context for general chats started from within a book
        launch_context = metadata and metadata.launch_context or nil,
        -- Store domain for filtering and context (optional, set at chat start only)
        domain = metadata and metadata.domain or nil,
        -- Store tags for organization (can be modified anytime)
        tags = metadata and metadata.tags or {},
        -- Store highlighted text for display toggle in continued chats (not in messages/export)
        original_highlighted_text = metadata and metadata.original_highlighted_text or nil,
    }

    local chat_path = doc_dir .. "/" .. chat_id .. ".lua"
    if lfs.attributes(chat_path, "mode") or lfs.attributes(chat_path .. ".old", "mode") then
        local existing_chat = self:loadChat(chat_path)
        if existing_chat then
            chat_data.title = existing_chat.title or chat_data.title
            chat_data.tags = existing_chat.tags or chat_data.tags
            chat_data.starred = existing_chat.starred
        end
    end

    local ok, err = FileStorage.backup(chat_path, true)
    if ok then ok, err = Write.settings(chat_path, "chat", chat_data) end
    if not ok then
        logger.warn("Failed to save chat history: ", err)
        return false
    end

    -- Update last opened tracking to keep it in sync when content is added
    -- This ensures last_opened and last_saved point to the same chat when content is modified
    local message_count = #chat_data.messages
    self:setLastOpenedChat(document_path, chat_id, message_count)

    logger.info("Saved chat history: " .. chat_id .. " for document: " .. document_path)
    return chat_id
end

-- Delete a chat
function LegacyWrites:deleteChat(document_path, chat_id)
    if not document_path or not chat_id then return false end

    -- Route to v2 or v1 storage
    if self:useDocSettingsStorage() then
        -- v2: DocSettings-based storage
        if document_path == "__GENERAL_CHATS__" then
            return self:deleteGeneralChat(chat_id)
        elseif document_path == "__MULTI_BOOK_CHATS__" then
            return self:deleteMultiBookChat(chat_id)
        else
            return self:deleteChatFromDocSettings(nil, chat_id, document_path)
        end
    else
        -- v1: Legacy hash-based storage
        local doc_dir = self:getDocumentChatDir(document_path)
        if not doc_dir then return false end

        local chat_path = doc_dir .. "/" .. chat_id .. ".lua"
        local removed, err = FileStorage.remove(chat_path .. ".old")
        if removed then removed, err = FileStorage.remove(chat_path) end
        if not removed then
            logger.warn("Failed to delete chat: ", err)
            return false
        end
        os.remove(doc_dir) -- Remove an empty legacy directory.
        logger.info("Deleted chat: " .. chat_id)
        return true
    end
end

-- Rename a chat
function LegacyWrites:renameChat(document_path, chat_id, new_title)
    if not document_path or not chat_id or not new_title then
        logger.warn("Cannot rename chat: missing document path, chat ID, or new title")
        return false
    end

    -- Route to v2 or v1 storage
    if self:useDocSettingsStorage() then
        -- v2: DocSettings-based storage
        if document_path == "__GENERAL_CHATS__" then
            return self:updateGeneralChat(chat_id, { title = new_title })
        elseif document_path == "__MULTI_BOOK_CHATS__" then
            return self:updateMultiBookChat(chat_id, { title = new_title })
        else
            return self:updateChatInDocSettings(nil, chat_id, { title = new_title }, document_path)
        end
    else
        -- v1: Legacy hash-based storage
        -- Load the chat
        local chat = self:getChatById(document_path, chat_id)
        if not chat then
            logger.warn("Cannot rename chat: chat not found")
            return false
        end

        chat.title = new_title
        return self:updateChatData(document_path, chat_id, chat)
    end
end

-- Update chat data (internal helper for tag operations)
function LegacyWrites:updateChatData(document_path, chat_id, chat_data)
    local doc_dir = self:getDocumentChatDir(document_path)
    if not doc_dir then return false end

    local chat_path = doc_dir .. "/" .. chat_id .. ".lua"

    local ok, err = FileStorage.backup(chat_path, true)
    if ok then ok, err = Write.settings(chat_path, "chat", chat_data) end
    if not ok then logger.warn("Failed to update chat data: ", err) end
    return ok and true or false
end

return LegacyWrites
