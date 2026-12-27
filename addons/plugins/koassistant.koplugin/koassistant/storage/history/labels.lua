local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

local Labels = {}

local function find(manager, document_path, chat_id, modern)
    if not modern then return manager:getChatById(document_path, chat_id) end
    if document_path == "__GENERAL_CHATS__" then
        return manager:getGeneralChatById(chat_id)
    elseif document_path == "__MULTI_BOOK_CHATS__" then
        return manager:getMultiBookChatById(chat_id)
    elseif lfs.attributes(document_path, "mode") then
        local settings = require("docsettings"):open(document_path)
        local chats = settings:readSetting("koassistant_chats", {})
        return chats[chat_id]
    end
end

local function update(manager, path, id, fields)
    if path == "__GENERAL_CHATS__" then
        return manager:updateGeneralChat(id, fields)
    elseif path == "__MULTI_BOOK_CHATS__" then
        return manager:updateMultiBookChat(id, fields)
    end
    return manager:updateChatInDocSettings(nil, id, fields, path)
end

function Labels:addTagToChat(document_path, chat_id, tag)
    if not document_path or not chat_id or not tag or tag == "" then
        logger.warn("Cannot add tag: missing required parameters")
        return false
    end

    -- Normalize the tag (trim whitespace)
    tag = tag:match("^%s*(.-)%s*$")
    if tag == "" then return false end

    local modern = self:useDocSettingsStorage()
    local chat = find(self, document_path, chat_id, modern)
    if not chat then
        logger.warn("Cannot add tag: chat not found")
        return false
    end
    chat.tags = chat.tags or {}
    for _, name in ipairs(chat.tags) do
        if name == tag then
            if not modern then logger.info("Tag already exists: " .. tag) end
            return true
        end
    end
    table.insert(chat.tags, tag)
    if modern then return update(self, document_path, chat_id, { tags = chat.tags }) end
    return self:updateChatData(document_path, chat_id, chat)
end

function Labels:removeTagFromChat(document_path, chat_id, tag)
    if not document_path or not chat_id or not tag then
        logger.warn("Cannot remove tag: missing required parameters")
        return false
    end

    local modern = self:useDocSettingsStorage()
    local chat = find(self, document_path, chat_id, modern)
    if not chat then
        logger.warn("Cannot remove tag: chat not found")
        return false
    end
    if not chat.tags then return true end
    if modern then
        local tags = {}
        for _, name in ipairs(chat.tags) do
            if name ~= tag then table.insert(tags, name) end
        end
        chat.tags = tags
        return update(self, document_path, chat_id, { tags = tags })
    end
    -- Legacy files remove only the first matching occurrence.
    for i, name in ipairs(chat.tags) do
        if name == tag then
            table.remove(chat.tags, i)
            return self:updateChatData(document_path, chat_id, chat)
        end
    end
    return true
end

local function setStar(manager, path, id, value)
    if manager:useDocSettingsStorage() then
        return update(manager, path, id, { starred = value })
    end
    local chat = manager:getChatById(path, id)
    if not chat then return false end
    chat.starred = value
    return manager:updateChatData(path, id, chat)
end

function Labels:starChat(document_path, chat_id)
    if not document_path or not chat_id then
        logger.warn("Cannot star chat: missing required parameters")
        return false
    end
    return setStar(self, document_path, chat_id, true)
end

function Labels:unstarChat(document_path, chat_id)
    if not document_path or not chat_id then
        logger.warn("Cannot unstar chat: missing required parameters")
        return false
    end
    return setStar(self, document_path, chat_id, false)
end

return Labels
