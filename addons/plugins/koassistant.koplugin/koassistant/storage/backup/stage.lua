local LuaSettings = require("luasettings")
local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")
local FileStorage = require("koassistant_file_storage")
local JSON = require("json")

local function copyOptional(manager, from, to, name)
    local path = from .. "/" .. name
    if lfs.attributes(path, "mode") == "file" then
        return manager:_copyFile(path, to .. "/" .. name)
    end
    return true
end

local function settings(self, temp_dir, options)
    local settings_dir = temp_dir .. "/settings"
    lfs.mkdir(settings_dir)

    local settings_file = self.SETTINGS_DIR .. "/koassistant_settings.lua"
    if lfs.attributes(settings_file, "mode") == "file" then
        if options.include_api_keys then
            -- Copy settings as-is
            local copied, err = self:_copyFile(settings_file, settings_dir .. "/koassistant_settings.lua")
            if not copied then return false, err end
        else
            local settings = LuaSettings:open(settings_file)
            local features = settings:readSetting("features") or {}
            features.api_keys = nil
            settings:saveSetting("features", features)
            local written, err = FileStorage.writeTable(settings_dir .. "/koassistant_settings.lua", settings.data)
            if not written then return false, err end
        end
    end
    for _, name in ipairs({ "koassistant_pinned_general.lua", "koassistant_pinned_multi_book.lua" }) do
        local ok, err = copyOptional(self, self.SETTINGS_DIR, settings_dir, name)
        if not ok then return false, err end
    end
    return true
end

local function configs(self, temp_dir, options)
    local dir = temp_dir .. "/configs"
    lfs.mkdir(dir)
    if options.include_api_keys then
        local ok, err = copyOptional(self, self.PLUGIN_DIR, dir, "apikeys.lua")
        if not ok then return false, err end
    end
    for _, name in ipairs({ "configuration.lua", "custom_actions.lua" }) do
        local ok, err = copyOptional(self, self.PLUGIN_DIR, dir, name)
        if not ok then return false, err end
    end
    return true
end

local function content(self, temp_dir)
    for _, name in ipairs({ "domains", "behaviors" }) do
        local path = self.PLUGIN_DIR .. "/" .. name
        if lfs.attributes(path, "mode") == "directory" then
            local ok, err = self:_copyDirectory(path, temp_dir .. "/" .. name, function(entry)
                return entry:match("%.md$") or entry:match("%.txt$")
            end)
            if not ok then return false, err end
        end
    end
    return true
end

local function chats(self, temp_dir)
    local ChatHistoryManager = require("koassistant_chat_history_manager")
    local chat_manager = ChatHistoryManager:new()

    if chat_manager:useDocSettingsStorage() then
        -- v2: Export chats to JSON
        local all_chats = self:exportAllChatsToTable()

        if next(all_chats) then
            local json_path = temp_dir .. "/koassistant_chats.json"
            local success, json_string = pcall(JSON.encode, all_chats)

            if not success then
                return false, "Failed to encode chats to JSON: " .. tostring(json_string)
            end

            local written, err = FileStorage.write(json_path, function(write) write(json_string) end)
            if not written then return false, err end

            logger.info("BackupManager: Exported chats to JSON (v2 storage)")
        else
            logger.info("BackupManager: No chats to backup (v2 storage)")
        end
    else
        -- v1: Copy legacy CHAT_DIR directory
        if lfs.attributes(self.CHAT_DIR, "mode") == "directory" then
            local dest_chats = temp_dir .. "/chats"
            local success, err_msg = self:_copyDirectory(self.CHAT_DIR, dest_chats, function(entry)
                return entry:match("%.lua$")
            end)
            if not success then return false, err_msg end
            logger.info("BackupManager: Backed up chats directory (v1 storage)")
        end
    end
    return true
end

return {
    settings = settings,
    configs = configs,
    content = content,
    chats = chats,
}
