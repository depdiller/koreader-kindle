local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

local DocumentReads = {}

function DocumentReads:getChatsFromDocSettings(ui)
    -- Extract document path from ui or use directly if string
    local document_path
    if type(ui) == "string" then
        document_path = ui
    elseif ui and ui.document and ui.document.file then
        document_path = ui.document.file
    else
        logger.warn("getChatsFromDocSettings: Missing ui or document_path")
        return {}
    end

    -- Verify document exists
    if not lfs.attributes(document_path, "mode") then
        logger.warn("getChatsFromDocSettings: Document not found: " .. document_path)
        return {}
    end

    -- Read chats from metadata.lua
    local DocSettings = require("docsettings")
    local doc_settings = DocSettings:open(document_path)
    local chats_table = doc_settings:readSetting("koassistant_chats", {})

    -- Convert table to sorted array
    local chats = {}
    for chat_id, chat_data in pairs(chats_table) do
        table.insert(chats, chat_data)
    end

    -- Sort by timestamp (newest first)
    table.sort(chats, function(a, b)
        return (a.timestamp or 0) > (b.timestamp or 0)
    end)

    logger.info("Loaded " .. #chats .. " chats from metadata.lua")
    return chats
end

-- Get specific chat by ID from metadata.lua
-- @param ui: ReaderUI object or document_path string
-- @param chat_id: Chat ID to load
-- @return chat data or nil if not found
function DocumentReads:getChatByIdFromDocSettings(ui, chat_id)
    if not chat_id then
        logger.warn("getChatByIdFromDocSettings: Missing chat_id")
        return nil
    end

    -- Extract document path from ui or use directly if string
    local document_path
    if type(ui) == "string" then
        document_path = ui
    elseif ui and ui.document and ui.document.file then
        document_path = ui.document.file
    else
        logger.warn("getChatByIdFromDocSettings: Missing ui or document_path")
        return nil
    end

    -- Verify document exists
    if not lfs.attributes(document_path, "mode") then
        logger.warn("getChatByIdFromDocSettings: Document not found: " .. document_path)
        return nil
    end

    -- Read chats from metadata.lua
    local DocSettings = require("docsettings")
    local doc_settings = DocSettings:open(document_path)
    local chats = doc_settings:readSetting("koassistant_chats", {})

    return chats[chat_id]
end

return DocumentReads
