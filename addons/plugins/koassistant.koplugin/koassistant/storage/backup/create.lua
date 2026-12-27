local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")
local FileStorage = require("koassistant_file_storage")

return function(stage)
    local Create = {}

    -- Create backup
    function Create:createBackup(options)
        -- Validate options
        options = options or {}
        if not options.include_settings and not options.include_configs and not options.include_content and not options.include_chats then
            return { success = false, error = "No backup options selected" }
        end

        -- Acquire lock to prevent concurrent backups (unless skip_lock is set for internal calls)
        if not options.skip_lock then
            local lock_acquired, lock_err = self:_acquireLock()
            if not lock_acquired then
                return { success = false, error = lock_err }
            end
        end

        -- Create temporary directory for staging (with random suffix to prevent collisions)
        local timestamp = self:_getTimestamp()
        local random_suffix = tostring(math.random(100000, 999999))
        local temp_dir = self.BACKUP_DIR .. "/.temp_" .. timestamp .. "_" .. random_suffix
        local prefix = options.restore_point and "koassistant_restore_point_" or "koassistant_backup_"
        local backup_name = prefix .. timestamp .. ".koa"
        local backup_path = self.BACKUP_DIR .. "/" .. backup_name

        -- Create temp directory
        if not lfs.attributes(temp_dir, "mode") then
            local success, err = lfs.mkdir(temp_dir)
            if not success then
                if not options.skip_lock then
                    self:_releaseLock()
                end
                return { success = false, error = "Failed to create temporary directory: " .. (err or "unknown error") }
            end
        end

        local function failBackup(err)
            self:_removeTempDir(temp_dir)
            if not options.skip_lock then self:_releaseLock() end
            return { success = false, error = err }
        end

        -- Count items for manifest
        local counts = self:_countItems(options)

        local ok, err
        if options.include_settings then
            ok, err = stage.settings(self, temp_dir, options)
            if not ok then return failBackup(err) end
        end
        if options.include_configs then
            ok, err = stage.configs(self, temp_dir, options)
            if not ok then return failBackup(err) end
        end
        if options.include_content then
            ok, err = stage.content(self, temp_dir)
            if not ok then return failBackup(err) end
        end
        if options.include_chats then
            ok, err = stage.chats(self, temp_dir)
            if not ok then return failBackup(err) end
        end

        -- Create manifest
        local manifest_json = self:_createManifest(options, counts)
        local written, write_err = FileStorage.write(temp_dir .. "/manifest.json", function(write) write(manifest_json) end)
        if not written then return failBackup(write_err) end

        -- Create archive
        local success, err_msg = self:_createArchive(temp_dir, backup_path)

        if not success then return failBackup(err_msg) end

        -- Clean up temp directory
        self:_removeTempDir(temp_dir)

        -- Release lock (only if we acquired it)
        if not options.skip_lock then
            self:_releaseLock()
        end

        -- Get backup size
        local backup_size = self:_getFileSize(backup_path)

        logger.info("BackupManager: Created backup: " .. backup_path .. " (" .. self:_formatSize(backup_size) .. ")")

        return {
            success = true,
            backup_path = backup_path,
            backup_name = backup_name,
            size = backup_size,
            counts = counts,
        }
    end

    return Create
end
