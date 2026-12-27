local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")
local _ = require("koassistant_gettext")

local Unified = {}

--[[
    Unified wrapper methods for UI compatibility

    These methods automatically route to v1 or v2 storage based on chat_storage_version.
    This allows UI code to remain unchanged while supporting both storage systems.
--]]

-- Unified method to get all documents with chats
-- @param ui: ReaderUI object (optional, only needed for v2 if opening specific book)
-- @return array of document objects with {path, title, author}
function Unified:getAllDocumentsUnified(ui)
    if self:useDocSettingsStorage() then
        -- v2/v3: Use chat index + general chats file
        local documents = {}
        local DocSettings = require("docsettings")

        -- Helper to get max timestamp from a list of chats
        local function getMaxTimestamp(chats)
            local max_ts = 0
            for _, chat in ipairs(chats) do
                if chat.timestamp and chat.timestamp > max_ts then
                    max_ts = chat.timestamp
                end
            end
            return max_ts
        end

        -- Add general chats as a pseudo-document
        local general_chats = self:getGeneralChats()
        if #general_chats > 0 then
            table.insert(documents, {
                path = "__GENERAL_CHATS__",
                title = _("General AI Chats"),
                author = nil,
                last_modified = getMaxTimestamp(general_chats),
            })
        end

        -- Add multi-book chats as a pseudo-document
        local multi_book_chats = self:getMultiBookChats()
        if #multi_book_chats > 0 then
            table.insert(documents, {
                path = "__MULTI_BOOK_CHATS__",
                title = _("Multi-Book Chats"),
                author = nil,
                last_modified = getMaxTimestamp(multi_book_chats),
            })
        end

        -- Add documents from chat index
        local index = self:getChatIndex()
        for doc_path, info in pairs(index) do
            if doc_path ~= "__GENERAL_CHATS__" then
                -- Check if document still exists at this path
                if lfs.attributes(doc_path, "mode") then
                    -- Try to get book metadata
                    local doc_settings = DocSettings:open(doc_path)
                    local doc_props = doc_settings:readSetting("doc_props")

                    local title = doc_props and doc_props.title or doc_path:match("([^/]+)$")
                    local author = doc_props and doc_props.authors or nil

                    table.insert(documents, {
                        path = doc_path,
                        title = title,
                        author = author,
                        last_modified = info.last_modified or 0,
                    })
                else
                    -- Path is stale (file moved or deleted)
                    -- Skip for now - will be fixed when user opens the document
                    logger.info("Skipping stale chat index path: " .. doc_path)
                end
            end
        end

        -- Sort: General/Multi-Book chats first, then by last_modified descending
        table.sort(documents, function(a, b)
            -- Special paths always come first
            local a_special = a.path == "__GENERAL_CHATS__" or a.path == "__MULTI_BOOK_CHATS__"
            local b_special = b.path == "__GENERAL_CHATS__" or b.path == "__MULTI_BOOK_CHATS__"
            if a_special and not b_special then return true end
            if b_special and not a_special then return false end
            -- If both special, General before Multi-Book
            if a_special and b_special then
                return a.path == "__GENERAL_CHATS__"
            end
            -- Both regular: sort by date (newest first)
            return (a.last_modified or 0) > (b.last_modified or 0)
        end)

        return documents
    else
        -- v1: Use existing method
        return self:getAllDocuments()
    end
end

-- Unified method to get chats for a document
-- @param ui: ReaderUI object (needed for v2 to access doc_settings)
-- @param document_path: Path to document or "__GENERAL_CHATS__"
-- @return array of chat objects sorted by timestamp (newest first)
function Unified:getChatsUnified(ui, document_path)
    if self:useDocSettingsStorage() then
        -- v2: Load from metadata.lua, general chats, or multi-book chats file
        if document_path == "__GENERAL_CHATS__" then
            return self:getGeneralChats()
        elseif document_path == "__MULTI_BOOK_CHATS__" then
            return self:getMultiBookChats()
        else
            -- Need to read chats from metadata.lua for the document
            local DocSettings = require("docsettings")
            if ui and ui.document and ui.document.file == document_path then
                -- Current document is open - use getChatsFromDocSettings for efficiency
                return self:getChatsFromDocSettings(ui)
            else
                -- Different document or no document open - read from metadata.lua
                if lfs.attributes(document_path, "mode") then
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

                    return chats
                else
                    logger.warn("Document not found: " .. document_path)
                    return {}
                end
            end
        end
    else
        -- v1: Use existing method
        return self:getChatsForDocument(document_path)
    end
end

return Unified
