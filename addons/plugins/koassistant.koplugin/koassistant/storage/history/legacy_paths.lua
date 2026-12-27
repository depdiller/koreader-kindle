local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")
local md5 = require("ffi/sha2").md5

local LegacyPaths = {}

-- Make sure the chat storage directory exists (only needed for v1 storage)
function LegacyPaths:ensureChatDirectory()
    local dir = self.CHAT_DIR
    if lfs.attributes(dir, "mode") then return end
    local previous = dir .. ".restore-previous"
    if lfs.attributes(previous, "mode") == "directory" then
        local recovered, err = os.rename(previous, dir)
        if not recovered then logger.warn("Cannot recover legacy chat directory:", err) end
        return
    end
    -- v2 storage creates document sidecars only when needed.
    if not self:useDocSettingsStorage() then
        logger.info("Creating chat history directory: " .. dir)
        lfs.mkdir(dir)
    end
end

-- Check if there are actual v1 chats to migrate (not just empty directory)
function LegacyPaths:hasV1Chats()
    local dir = self.CHAT_DIR
    if not lfs.attributes(dir, "mode") then
        return false
    end
    -- Look for subdirectories (doc hashes) containing .lua chat files
    for doc_hash in lfs.dir(dir) do
        if doc_hash ~= "." and doc_hash ~= ".." then
            local doc_dir = dir .. "/" .. doc_hash
            if lfs.attributes(doc_dir, "mode") == "directory" then
                for filename in lfs.dir(doc_dir) do
                    if filename:match("%.lua$") and filename ~= "." and filename ~= ".." then
                        return true  -- Found at least one chat file
                    end
                end
            end
        end
    end
    return false
end

-- Get document hash for consistent filename generation
function LegacyPaths:getDocumentHash(document_path)
    if not document_path then return nil end
    return md5(document_path)
end

-- Get document path from hash
function LegacyPaths:getDocumentPathFromHash(doc_hash)
    -- Look through the document directories
    local doc_dir = self.CHAT_DIR .. "/" .. doc_hash
    if lfs.attributes(doc_dir, "mode") then
        -- Try to find a chat file to extract document_path
        for filename in lfs.dir(doc_dir) do
            if filename:match("%.lua$") then
                local chat_path = doc_dir .. "/" .. filename
                local chat = self:loadChat(chat_path)
                if chat and chat.document_path then
                    return chat.document_path
                end
            end
        end
    end
    return nil
end

-- Get document-specific chat directory
function LegacyPaths:getDocumentChatDir(document_path, create)
    local doc_hash = self:getDocumentHash(document_path)
    if not doc_hash then return nil end

    local doc_dir = self.CHAT_DIR .. "/" .. doc_hash
    if lfs.attributes(doc_dir, "mode") == "directory" then return doc_dir end
    if create and lfs.mkdir(doc_dir) then return doc_dir end
end

-- Generate a unique ID for a new chat
-- Format: timestamp_random (e.g., "1706889600_847291")
-- Using 6-digit random for ~1/900000 collision chance per second
function LegacyPaths:generateChatId()
    return os.time() .. "_" .. math.random(100000, 999999)
end

return LegacyPaths
