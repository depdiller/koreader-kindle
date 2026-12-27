local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

local Write = require("koassistant.storage.history.writes")

local LastOpened = {}

-- Settings file for tracking last opened chat
local LAST_OPENED_FILE = DataStorage:getSettingsDir() .. "/koassistant_last_opened.lua"

-- Track the last opened chat (called when a chat is opened/continued)
-- @param document_path: The document path
-- @param chat_id: The chat ID
-- @param message_count: Optional message count to track if chat was modified
function LastOpened:setLastOpenedChat(document_path, chat_id, message_count)
    if not document_path or not chat_id then
        logger.warn("setLastOpenedChat: Missing document_path or chat_id")
        return false
    end

    local ok, err = Write.settings(LAST_OPENED_FILE, "last_opened", {
        document_path = document_path,
        chat_id = chat_id,
        timestamp = os.time(),
        message_count = message_count or 0,
    })
    if not ok then
        logger.warn("Failed to save last opened chat: ", err)
        return false
    end
    logger.info("Saved last opened chat: " .. chat_id .. " for document: " .. document_path ..
                (message_count and (" with " .. message_count .. " messages") or ""))
    return true
end

-- Get the last opened chat (regardless of when it was last saved)
function LastOpened:getLastOpenedChat()
    local settings = LuaSettings:open(LAST_OPENED_FILE)
    local last_opened = settings:readSetting("last_opened")

    if not last_opened or not last_opened.document_path or not last_opened.chat_id then
        logger.info("No last opened chat found")
        return nil, nil
    end

    -- Try to load the chat from disk
    local chat
    if self:useDocSettingsStorage() then
        -- v2: metadata.lua, general, or multi-book storage
        if last_opened.document_path == "__GENERAL_CHATS__" then
            chat = self:getGeneralChatById(last_opened.chat_id)
        elseif last_opened.document_path == "__MULTI_BOOK_CHATS__" then
            chat = self:getMultiBookChatById(last_opened.chat_id)
        else
            -- Read chat from metadata.lua for that document
            if lfs.attributes(last_opened.document_path, "mode") then
                local DocSettings = require("docsettings")
                local doc_settings = DocSettings:open(last_opened.document_path)
                local chats = doc_settings:readSetting("koassistant_chats", {})
                chat = chats[last_opened.chat_id]
            end
        end
    else
        -- v1: Legacy hash-based storage
        chat = self:getChatById(last_opened.document_path, last_opened.chat_id)
    end

    if not chat then
        logger.warn("Last opened chat no longer exists: " .. last_opened.chat_id)
        return nil, nil
    end

    return chat, last_opened.document_path
end

return LastOpened
