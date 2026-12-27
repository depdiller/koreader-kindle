local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

-- Keep the chat recovery result even when the import raises and the outer
-- restore has to roll back settings. Restore points do not contain chats.
local function importChats(self, temp_dir, merge_mode, report)
    -- Detect backup format: JSON (v2) or directory (v1)
    local json_path = temp_dir .. "/koassistant_chats.json"
    local backup_chats_dir = temp_dir .. "/chats"

    if lfs.attributes(json_path, "mode") == "file" then
        -- v2: JSON backup - restore to DocSettings
        logger.info("BackupManager: Restoring chats from JSON (v2 format)")

        local json_success, json_err, missing, recovery_error = self:restoreChatsFromJSON(json_path, merge_mode)
        report.chat_recovery_error = recovery_error
        assert(json_success, json_err)
        for _, path in ipairs(missing or {}) do
            table.insert(report.warnings, "Skipped chats for missing document: " .. path)
        end
    elseif lfs.attributes(backup_chats_dir, "mode") == "directory" then
        -- v1: Legacy directory backup - restore to CHAT_DIR
        logger.info("BackupManager: Restoring chats from directory (v1 format)")

        local copied, err = self:_restoreLegacyChats(backup_chats_dir, merge_mode)
        if not copied then
            table.insert(report.warnings, "Failed to restore some chats: " .. (err or "unknown error"))
        end
    else
        logger.warn("BackupManager: No chat backup found in archive (neither JSON nor directory)")
    end
end

local function rollback(self, path, restoreBackup, restore_error, chat_recovery_error)
    logger.warn("BackupManager: Attempting rollback to restore point...")

    -- Attempt rollback
    local rollback_options = {
        skip_restore_point = true,  -- Don't create another restore point
        restore_settings = true,
        restore_api_keys = true,
        restore_configs = true,
        restore_content = true,
        restore_chats = false,
        merge_mode = false,  -- Full replace for rollback
    }

    local rollback_result = restoreBackup(self, path, rollback_options, true)

    if rollback_result.success and not chat_recovery_error then
        logger.info("BackupManager: Successfully rolled back to restore point")
        return {
            success = false,
            error = "Restore failed and was rolled back: " .. restore_error,
            rolled_back = true,
        }
    else
        local rollback_error = chat_recovery_error or rollback_result.error
        logger.err("BackupManager: Rollback also failed:", rollback_error)
        return {
            success = false,
            error = "Restore failed AND rollback failed. Manual recovery may be needed. Original error: " .. restore_error,
            rolled_back = false,
            rollback_error = rollback_error,
        }
    end
end

local function prepare(self, backup_path, options)
    local validation = self:validateBackup(backup_path)
    if not validation.valid then
        return nil, "Backup validation failed: " .. table.concat(validation.errors, ", ")
    end
    local manifest = validation.manifest
    local restore_api_keys = options.restore_api_keys and manifest.contents.api_keys
    local restore_point_path
    if not options.skip_restore_point then
        local point = self:createRestorePoint()
        if not point.success then
            logger.warn("BackupManager: Failed to create restore point: " .. (point.error or "unknown error"))
            return nil, "Failed to create restore point. Aborting restore for safety."
        end
        restore_point_path = point.backup_path
    end

    -- Extract backup to temp directory (with random suffix)
    local random_suffix = tostring(os.time()) .. "_" .. tostring(math.random(100000, 999999))
    local temp_dir = self.BACKUP_DIR .. "/.temp_restore_" .. random_suffix
    local success, err_msg = self:_extractArchive(backup_path, temp_dir)
    if not success then return nil, err_msg end
    return {
        temp_dir = temp_dir,
        manifest = manifest,
        restore_api_keys = restore_api_keys,
        restore_point_path = restore_point_path,
    }
end

return function(restoreSettings, restoreContent)
    local Restore = {}

    local function apply(self, prepared, options, report)
        local dir, manifest = prepared.temp_dir, prepared.manifest
        if options.restore_settings ~= false and manifest.contents.settings then
            restoreSettings(self, dir, options.merge_mode, prepared.restore_api_keys, report.warnings)
        end
        restoreContent(self, dir, options, manifest, prepared.restore_api_keys)
        if options.restore_chats and manifest.contents.chats then
            importChats(self, dir, options.merge_mode, report)
        end
    end

    -- Restore from backup (with atomic rollback on failure)
    local function restoreBackup(self, backup_path, options, lock_held)
        options = options or {}

        if not lock_held then
            local lock_acquired, lock_err = self:_acquireLock()
            if not lock_acquired then
                return { success = false, error = lock_err }
            end
        end

        local function releaseLock()
            if not lock_held then self:_releaseLock() end
        end
        local prepared, problem = prepare(self, backup_path, options)
        if not prepared then
            releaseLock()
            return { success = false, error = problem }
        end

        local report = { warnings = {} }
        local ok, err = pcall(apply, self, prepared, options, report)
        self:_removeTempDir(prepared.temp_dir)
        if ok then
            releaseLock()
            logger.info("BackupManager: Successfully restored backup: " .. backup_path)
            return { success = true, conflicts = {}, warnings = report.warnings }
        end

        logger.err("BackupManager: Restore failed:", err or "unknown error")
        local reason = err or "Restore operation failed"
        local result
        if prepared.restore_point_path and not options.skip_restore_point then
            result = rollback(self, prepared.restore_point_path, restoreBackup, reason, report.chat_recovery_error)
        else
            result = { success = false, error = reason, rollback_error = report.chat_recovery_error }
        end
        releaseLock()
        return result
    end

    function Restore:restoreBackup(backup_path, options)
        return restoreBackup(self, backup_path, options)
    end

    return Restore
end
