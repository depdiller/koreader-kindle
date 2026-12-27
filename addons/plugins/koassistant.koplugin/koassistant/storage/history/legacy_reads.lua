local LuaSettings = require("luasettings")
local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")
local _ = require("koassistant_gettext")

local LegacyReads = {}

local function hasChats(dir)
    for filename in lfs.dir(dir) do
        if filename:match("%.lua$") then return true end
    end
    return false
end

local function document(self, doc_hash, doc_dir)
    local document_path = self:getDocumentPathFromHash(doc_hash)
    if not document_path then return end
    local document_title, book_author
    if document_path == "__GENERAL_CHATS__" then
        document_title = _("General AI Chats")
    elseif document_path == "__MULTI_BOOK_CHATS__" then
        document_title = _("Multi-Book Chats")
    else
        -- Try to get book metadata from one of the chats
        local book_title_found = nil
        local book_author_found = nil
        logger.info("ChatHistoryManager: Looking for metadata in " .. doc_dir)
        for filename in lfs.dir(doc_dir) do
            if filename:match("%.lua$") then
                local chat_path = doc_dir .. "/" .. filename
                local chat = self:loadChat(chat_path)
                if chat then
                    logger.info("ChatHistoryManager: Loaded chat - book_title: " .. (chat.book_title or "nil") .. ", book_author: " .. (chat.book_author or "nil"))
                    if chat.book_title or chat.book_author then
                        book_title_found = chat.book_title
                        book_author_found = chat.book_author
                        break
                    end
                end
            end
        end

        -- Use book metadata if available, otherwise fall back to filename
        if book_title_found then
            document_title = book_title_found
            book_author = book_author_found
            logger.info("ChatHistoryManager: Using metadata - title: " .. document_title .. ", author: " .. (book_author or "nil"))
        else
            -- Get the document title (just the filename without path)
            document_title = document_path:match("([^/]+)$") or document_path
            logger.info("ChatHistoryManager: No metadata found, using filename: " .. document_title)
        end
    end
    return { hash = doc_hash, path = document_path, title = document_title, author = book_author }
end

function LegacyReads:getAllDocuments()
    local documents = {}
    if lfs.attributes(self.CHAT_DIR, "mode") then
        for hash in lfs.dir(self.CHAT_DIR) do
            if hash ~= "." and hash ~= ".." then
                local dir = self.CHAT_DIR .. "/" .. hash
                if lfs.attributes(dir, "mode") == "directory" and hasChats(dir) then
                    local doc = document(self, hash, dir)
                    if doc then table.insert(documents, doc) end
                end
            end
        end
    end
    -- Sort: General AI Chats first, Multi-Book Chats second, then books alphabetically
    table.sort(documents, function(a, b)
        -- General chats always come first
        if a.path == "__GENERAL_CHATS__" then
            return true
        elseif b.path == "__GENERAL_CHATS__" then
            return false
        end
        -- Multi-book chats come second
        if a.path == "__MULTI_BOOK_CHATS__" then
            return true
        elseif b.path == "__MULTI_BOOK_CHATS__" then
            return false
        end

        -- Sort alphabetically by title
        return a.title < b.title
    end)

    return documents
end

-- Get all chats for a document
function LegacyReads:getChatsForDocument(document_path)
    if not document_path then
        logger.warn("Cannot get chats: document_path is nil")
        return {}
    end

    local doc_dir = self:getDocumentChatDir(document_path)
    if not doc_dir or not lfs.attributes(doc_dir, "mode") then
        logger.info("No chat directory found for document: " .. document_path)
        return {}
    end

    local chats = {}
    for filename in lfs.dir(doc_dir) do
        -- Skip . and .. and backup files ending with .old
        if filename:match("%.lua$") then
            local chat_path = doc_dir .. "/" .. filename
            logger.info("Loading chat file: " .. chat_path)
            local chat = self:loadChat(chat_path)
            if chat then
                logger.info("Loaded chat: " .. (chat.id or "unknown") .. " - " .. (chat.title or "Untitled"))
                table.insert(chats, chat)
            end
        end
    end

    -- Sort by timestamp (newest first)
    table.sort(chats, function(a, b)
        return (a.timestamp or 0) > (b.timestamp or 0)
    end)

    logger.info("Found " .. #chats .. " chats for document: " .. document_path)
    return chats
end

-- Load a chat from file
function LegacyReads:loadChat(chat_path)
    local ok, settings = pcall(LuaSettings.open, LuaSettings, chat_path)
    if not ok or not settings then
        logger.warn("Failed to open chat file: " .. chat_path)
        return nil
    end

    local chat_data = settings:readSetting("chat")
    if not chat_data then
        logger.warn("No chat data found in file: " .. chat_path)
        return nil
    end

    -- Validate required fields
    if not chat_data.id then
        logger.warn("Chat missing ID in file: " .. chat_path)
        chat_data.id = string.gsub(chat_path, "^.*/([^/]+)%.lua$", "%1")
    end

    if not chat_data.messages or #chat_data.messages == 0 then
        logger.warn("Chat has no messages in file: " .. chat_path)
    end

    return chat_data
end

-- Get a specific chat by ID
function LegacyReads:getChatById(document_path, chat_id)
    if not document_path or not chat_id then return nil end

    -- Route to v2 or v1 storage
    if self:useDocSettingsStorage() then
        -- v2: metadata.lua, general chats, or multi-book chats storage
        if document_path == "__GENERAL_CHATS__" then
            return self:getGeneralChatById(chat_id)
        elseif document_path == "__MULTI_BOOK_CHATS__" then
            return self:getMultiBookChatById(chat_id)
        else
            -- Read chat from metadata.lua
            if lfs.attributes(document_path, "mode") then
                local DocSettings = require("docsettings")
                local doc_settings = DocSettings:open(document_path)
                local chats = doc_settings:readSetting("koassistant_chats", {})
                return chats[chat_id]
            else
                logger.warn("getChatById: Document not found: " .. document_path)
                return nil
            end
        end
    else
        -- v1: Legacy hash-based storage
        local doc_dir = self:getDocumentChatDir(document_path)
        if not doc_dir then return nil end

        local chat_path = doc_dir .. "/" .. chat_id .. ".lua"
        return self:loadChat(chat_path)
    end
end

return LegacyReads
