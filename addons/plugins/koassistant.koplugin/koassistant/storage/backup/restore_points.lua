local logger = require("logger")
local JSON = require("json")

return function(settings, RestoreFiles)
    local RestorePoints = {}

    -- Create restore point before restoring
    function RestorePoints:createRestorePoint()
        logger.info("BackupManager: Creating restore point")

        -- Create backup of current state
        -- NOTE: skip_lock is true because this is always called from within restoreBackup()
        -- which has already acquired the lock
        local options = {
            include_settings = true,
            include_api_keys = true,
            include_configs = true,
            include_content = true,
            include_chats = false,  -- Don't include chats in restore points
            notes = "Automatic restore point",
            skip_lock = true,  -- Don't try to acquire lock (already held by caller)
        }

        options.restore_point = true
        return self:createBackup(options)
    end

    local restoreChats = require("koassistant_restore_chats")

    function RestorePoints:restoreChatsFromJSON(json_path, merge_mode)
        local ChatHistoryManager = require("koassistant_chat_history_manager")
        local chat_manager = ChatHistoryManager:new()
        local file, err = io.open(json_path, "r")
        if not file then return false, err end
        local content = file:read("*all")
        file:close()
        local decoded, all_chats = pcall(JSON.decode, content)
        if not decoded or type(all_chats) ~= "table" then
            return false, "Invalid chat JSON"
        end

        return restoreChats(chat_manager, all_chats, merge_mode, settings(), RestoreFiles)
    end

    return RestorePoints
end
