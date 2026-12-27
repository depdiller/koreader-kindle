local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

local Write = require("koassistant.storage.history.writes")

local DocumentWrites = {}

function DocumentWrites:saveChatToDocSettings(ui, chat_data)
    if not chat_data or not chat_data.id then
        logger.warn("saveChatToDocSettings: Missing chat_data or chat_data.id")
        return false
    end

    if not chat_data.document_path or chat_data.document_path == "__GENERAL_CHATS__" or chat_data.document_path == "__MULTI_BOOK_CHATS__" then
        logger.warn("saveChatToDocSettings: Invalid document_path, use saveGeneralChat or saveMultiBookChat instead")
        return false
    end

    -- Verify document exists
    if not lfs.attributes(chat_data.document_path, "mode") then
        logger.warn("saveChatToDocSettings: Document not found: " .. chat_data.document_path)
        return false
    end

    local doc_settings = self.getDocumentSettings(chat_data.document_path, ui)
    local chats = Write.copy(doc_settings:readSetting("koassistant_chats", {}))
    chats[chat_data.id] = chat_data

    local ok, err = Write.metadata(doc_settings, chats)
    if not ok then
        logger.warn("saveChatToDocSettings: " .. (err or "Write failed"))
        return false
    end

    -- Update chat index
    self:updateChatIndex(chat_data.document_path, "save", chat_data.id, chats)

    -- Track as last opened chat
    self:setLastOpenedChat(chat_data.document_path, chat_data.id)

    logger.info("Saved chat to metadata.lua: " .. chat_data.id .. " (" .. chat_data.document_path .. ")")
    return chat_data.id
end

function DocumentWrites:deleteChatFromDocSettings(ui, chat_id, document_path)
    if not chat_id then
        logger.warn("deleteChatFromDocSettings: Missing chat_id")
        return false
    end

    local actual_doc_path = document_path or (ui and ui.document and ui.document.file)

    if not actual_doc_path then
        logger.warn("deleteChatFromDocSettings: Missing document_path")
        return false
    end

    -- Verify document exists
    if not lfs.attributes(actual_doc_path, "mode") then
        logger.warn("deleteChatFromDocSettings: Document not found: " .. actual_doc_path)
        return false
    end

    local doc_settings = self.getDocumentSettings(actual_doc_path, ui)
    local chats = Write.copy(doc_settings:readSetting("koassistant_chats", {}))

    -- Check if chat exists
    if not chats[chat_id] then
        logger.warn("deleteChatFromDocSettings: Chat not found: " .. chat_id)
        return false
    end

    -- Delete the chat
    chats[chat_id] = nil

    local ok, err = Write.metadata(doc_settings, chats)
    if not ok then
        logger.warn("deleteChatFromDocSettings: " .. (err or "Write failed"))
        return false
    end

    -- Update chat index
    self:updateChatIndex(actual_doc_path, "delete", chat_id, chats)

    logger.info("Deleted chat from metadata.lua: " .. chat_id)
    return true
end

-- Update chat in metadata.lua (for rename, tags, etc.)
-- @param ui: ReaderUI object or nil
-- @param chat_id: Chat ID to update
-- @param updates: Table of fields to update
-- @param document_path: Document path (required if ui is nil or doesn't have document.file)
-- @return true on success, false on failure
function DocumentWrites:updateChatInDocSettings(ui, chat_id, updates, document_path)
    if not chat_id or not updates then
        logger.warn("updateChatInDocSettings: Missing chat_id or updates")
        return false
    end

    local actual_doc_path = document_path or (ui and ui.document and ui.document.file)

    if not actual_doc_path then
        logger.warn("updateChatInDocSettings: Missing document_path")
        return false
    end

    -- Verify document exists
    if not lfs.attributes(actual_doc_path, "mode") then
        logger.warn("updateChatInDocSettings: Document not found: " .. actual_doc_path)
        return false
    end

    local doc_settings = self.getDocumentSettings(actual_doc_path, ui)
    local chats = Write.copy(doc_settings:readSetting("koassistant_chats", {}))

    -- Check if chat exists
    if not chats[chat_id] then
        logger.warn("updateChatInDocSettings: Chat not found: " .. chat_id)
        return false
    end

    local chat = Write.copy(chats[chat_id])
    for key, value in pairs(updates) do
        chat[key] = value
    end
    chats[chat_id] = chat

    local ok, err = Write.metadata(doc_settings, chats)
    if not ok then
        logger.warn("updateChatInDocSettings: " .. (err or "Write failed"))
        return false
    end

    logger.info("Updated chat in metadata.lua: " .. chat_id)
    return true
end

return DocumentWrites
