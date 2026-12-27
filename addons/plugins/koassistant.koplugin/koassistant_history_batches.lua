local LuaSettings = require("luasettings")
local logger = require("logger")
local util = require("util")
local lfs = require("libs/libkoreader-lfs")

local History = require("koassistant_history_rules")

local function standaloneFile(self, document_path)
    return document_path == "__GENERAL_CHATS__" and self.GENERAL_CHAT_FILE
        or document_path == "__MULTI_BOOK_CHATS__" and self.MULTI_BOOK_CHAT_FILE
end

return function(ChatHistoryManager, safeWriteToMetadata, safeWriteToLuaSettings, copyFields, settings_store)
    local function deleteLegacyChatDirectory(directory)
        if lfs.attributes(directory, "mode") ~= "directory" then return 0, false end

        local chats = {}
        local failed_backups = {}
        for filename in lfs.dir(directory) do
            local path = directory .. "/" .. filename
            if lfs.attributes(path, "mode") == "file" then
                local primary = filename:match("^(.*)%.old$")
                if primary then
                    -- LoadChat may fall back to this file when the primary is removed.
                    if not os.remove(path) then failed_backups[primary] = true end
                else
                    chats[#chats + 1] = filename
                end
            end
        end

        local deleted = 0
        local failed = next(failed_backups) ~= nil
        for _, filename in ipairs(chats) do
            if not failed_backups[filename] and os.remove(directory .. "/" .. filename) then
                deleted = deleted + 1
            else
                failed = true
            end
        end
        if not failed then os.remove(directory) end
        return deleted, failed
    end

    function ChatHistoryManager:importLegacyChats(document_path, legacy_chats)
        local storage_file = standaloneFile(self, document_path)
        local settings, key
        if storage_file then
            settings = LuaSettings:open(storage_file)
            key = "chats"
        else
            settings = ChatHistoryManager.getDocumentSettings(document_path)
            key = "koassistant_chats"
        end
        local chats = History.importLegacy(settings:readSetting(key, {}), legacy_chats, copyFields, util.tableEquals)

        if storage_file then return safeWriteToLuaSettings(storage_file, chats) end
        local ok, err = safeWriteToMetadata(settings, chats)
        if ok then self:updateChatIndex(document_path, "save", nil, chats) end
        return ok, err
    end

    function ChatHistoryManager:chatRestorePaths(document_path)
        local file = standaloneFile(self, document_path)
        if file then return { file } end

        local settings = self.getDocumentSettings(document_path)
        local paths = {}
        local function addMetadata(directory)
            if not directory then return end
            local path = directory .. "/" .. settings.sidecar_filename
            paths[#paths + 1] = path
            paths[#paths + 1] = path .. ".old"
        end
        addMetadata(settings.doc_sidecar_dir)
        addMetadata(settings.dir_sidecar_dir)
        local hash_dir = settings.hash_sidecar_dir
        if not hash_dir and settings_store():readSetting("document_metadata_folder", "doc") == "hash" then
            hash_dir = settings:getSidecarDir(document_path, "hash")
        end
        addMetadata(hash_dir)
        for _, candidate in ipairs(settings.candidates or {}) do
            paths[#paths + 1] = candidate.path
        end
        local previous = settings:readSetting("koassistant_chats")
        return paths, function()
            settings:saveSetting("koassistant_chats", previous)
        end
    end

    function ChatHistoryManager:restoreChats(document_path, restored_chats, merge)
        local file = standaloneFile(self, document_path)
        local settings = file and LuaSettings:open(file) or ChatHistoryManager.getDocumentSettings(document_path)
        local key = file and "chats" or "koassistant_chats"
        local chats = merge and copyFields(settings:readSetting(key, {})) or {}
        for id, chat in pairs(restored_chats) do chats[id] = chat end

        if file then return safeWriteToLuaSettings(file, chats) end
        local ok, err = safeWriteToMetadata(settings, chats, true)
        if ok then self:updateChatIndex(document_path, "restore", nil, chats) end
        return ok, err
    end

    -- Returns the number of deleted chats and whether any deletion failed.
    function ChatHistoryManager:deleteAllChatsForDocument(document_path)
        if not document_path then return 0, false end
        if not self:useDocSettingsStorage() then
            local hash = self:getDocumentHash(document_path)
            if not hash then return 0, false end
            return deleteLegacyChatDirectory(self.CHAT_DIR .. "/" .. hash)
        end

        local storage_file = standaloneFile(self, document_path)
        local count, ok, err
        if storage_file then
            local settings = LuaSettings:open(storage_file)
            count = util.tableSize(settings:readSetting("chats") or {})
            if count == 0 then return 0, false end
            ok, err = safeWriteToLuaSettings(storage_file, {})
        else
            if not lfs.attributes(document_path, "mode") then return 0, true end
            local settings = ChatHistoryManager.getDocumentSettings(document_path)
            count = util.tableSize(settings:readSetting("koassistant_chats") or {})
            ok = true
            if count > 0 then ok, err = safeWriteToMetadata(settings, {}) end
            if ok then self:updateChatIndex(document_path, "delete", nil, {}) end
        end
        if not ok then
            logger.warn("Could not delete chats for " .. document_path .. ": " .. tostring(err))
            return 0, true
        end
        logger.info("Deleted " .. count .. " chats for " .. document_path)
        return count, false
    end

    -- Returns deleted chats, locations with deletions, and locations with failures.
    function ChatHistoryManager:deleteAllChats()
        local total_deleted = 0
        local locations_deleted = 0
        local locations_failed = 0
        local function collect(count, failed)
            total_deleted = total_deleted + count
            if count > 0 then locations_deleted = locations_deleted + 1 end
            if failed then locations_failed = locations_failed + 1 end
        end

        if self:useDocSettingsStorage() then
            local targets = { "__GENERAL_CHATS__", "__MULTI_BOOK_CHATS__" }
            for path in pairs(self:getChatIndex()) do targets[#targets + 1] = path end
            -- Each location removes its own index entry only after a successful write.
            for _, path in ipairs(targets) do collect(self:deleteAllChatsForDocument(path)) end
        elseif lfs.attributes(self.CHAT_DIR, "mode") == "directory" then
            for hash in lfs.dir(self.CHAT_DIR) do
                if hash ~= "." and hash ~= ".." then
                    collect(deleteLegacyChatDirectory(self.CHAT_DIR .. "/" .. hash))
                end
            end
        end

        logger.info("Deleted " .. total_deleted .. " chats from " .. locations_deleted .. " locations")
        return total_deleted, locations_deleted, locations_failed
    end
end
