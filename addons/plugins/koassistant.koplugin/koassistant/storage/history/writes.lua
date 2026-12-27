local FileStorage = require("koassistant_file_storage")
local LuaSettings = require("luasettings")

-- Validate chat data structure before writing
-- @param chat: Chat object to validate
-- @return true if valid, false + error message if invalid
local function validateChatData(chat)
    if type(chat) ~= "table" then
        return false, "Invalid chat data"
    end
    if not chat.id then
        return false, "Missing chat ID"
    end
    if not chat.messages or type(chat.messages) ~= "table" then
        return false, "Invalid messages structure"
    end
    if not chat.timestamp or type(chat.timestamp) ~= "number" then
        return false, "Invalid timestamp"
    end
    return true
end

local function copyFields(source)
    local result = {}
    for key, value in pairs(source) do result[key] = value end
    return result
end

local function safeWriteToMetadata(doc_settings, chats, keep_custom_metadata)
    for chat_id, chat in pairs(chats) do
        local valid, err = validateChatData(chat)
        if not valid then return false, "Invalid chat " .. tostring(chat_id) .. ": " .. err end
    end

    local settings = copyFields(doc_settings.data)
    settings.koassistant_chats = chats
    local location, err = FileStorage.writeDocumentSettings(doc_settings, settings, keep_custom_metadata)
    if not location then return false, "Write failed: " .. tostring(err or "no writable metadata directory") end

    doc_settings:saveSetting("koassistant_chats", chats)
    return true
end

-- Dedicated files use the existing LuaSettings data format and backup reader.
local function writeChatSettings(file_path, key, value)
    local settings = LuaSettings:open(file_path)
    settings:saveSetting(key, value)
    return FileStorage.writeTable(file_path, settings.data)
end

local function safeWriteToLuaSettings(file_path, chats)
    for chat_id, chat in pairs(chats) do
        local valid, err = validateChatData(chat)
        if not valid then return false, "Invalid chat " .. tostring(chat_id) .. ": " .. err end
    end
    return writeChatSettings(file_path, "chats", chats)
end

return {
    copy = copyFields,
    metadata = safeWriteToMetadata,
    settings = writeChatSettings,
    chats = safeWriteToLuaSettings,
}
