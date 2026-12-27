local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

local Workspace = {}

-- Ensure backup directory exists
function Workspace:_ensureBackupDirectory()
    if not lfs.attributes(self.BACKUP_DIR, "mode") then
        logger.info("BackupManager: Creating backup directory: " .. self.BACKUP_DIR)
        lfs.mkdir(self.BACKUP_DIR)
    end
end

-- Sanitize path for shell command usage
-- CRITICAL: Prevents command injection via malicious filenames
function Workspace:_sanitizePath(path)
    if not path then
        return nil, "Path is nil"
    end

    -- Check for dangerous characters that could enable command injection
    -- Double quotes, backticks, dollar signs, backslashes, semicolons
    if path:match('["`$\\;]') then
        logger.err("BackupManager: Dangerous characters detected in path:", path)
        return nil, "Path contains dangerous characters"
    end

    -- Check for command substitution patterns
    if path:match("$%(") or path:match("%$%{") then
        logger.err("BackupManager: Command substitution detected in path:", path)
        return nil, "Path contains command substitution"
    end

    return path
end

-- Acquire lock for backup/restore operations
function Workspace:_acquireLock()
    -- Check if lock exists
    local lock_attr = lfs.attributes(self.LOCK_FILE, "mode")
    if lock_attr == "file" then
        -- Check if lock is stale (older than LOCK_TIMEOUT)
        local mtime = lfs.attributes(self.LOCK_FILE, "modification")
        if mtime and (os.time() - mtime < self.LOCK_TIMEOUT) then
            logger.warn("BackupManager: Another backup operation is in progress")
            return false, "Another backup or restore operation is in progress. Please wait."
        else
            logger.info("BackupManager: Removing stale lock file")
            os.remove(self.LOCK_FILE)
        end
    end

    -- Create lock file
    local lock_file = io.open(self.LOCK_FILE, "w")
    if not lock_file then
        logger.err("BackupManager: Failed to create lock file")
        return false, "Failed to acquire lock"
    end
    lock_file:write(tostring(os.time()))
    lock_file:close()

    logger.dbg("BackupManager: Lock acquired")
    return true
end

-- Release lock after backup/restore operation
function Workspace:_releaseLock()
    if lfs.attributes(self.LOCK_FILE, "mode") == "file" then
        os.remove(self.LOCK_FILE)
        logger.dbg("BackupManager: Lock released")
    end
end

-- Clean up stale lock files (called on init)
function Workspace:_cleanupStaleLocks()
    local lock_attr = lfs.attributes(self.LOCK_FILE, "mode")
    if lock_attr == "file" then
        local mtime = lfs.attributes(self.LOCK_FILE, "modification")
        if mtime and (os.time() - mtime > self.LOCK_TIMEOUT) then
            logger.info("BackupManager: Cleaning up stale lock file")
            os.remove(self.LOCK_FILE)
        end
    end
end

-- Clean up stale temporary directories (called on init)
function Workspace:_cleanupStaleTempDirs()
    if not lfs.attributes(self.BACKUP_DIR, "mode") then
        return
    end

    local current_time = os.time()
    local TEMP_MAX_AGE = 3600  -- 1 hour

    for entry in lfs.dir(self.BACKUP_DIR) do
        if entry:match("^%.temp_") then
            local temp_path = self.BACKUP_DIR .. "/" .. entry
            local attr = lfs.attributes(temp_path, "mode")

            if attr == "directory" then
                local mtime = lfs.attributes(temp_path, "modification")
                if mtime and (current_time - mtime > TEMP_MAX_AGE) then
                    logger.info("BackupManager: Cleaning up stale temp directory:", entry)
                    -- Use sanitized path for cleanup
                    local safe_path, err = self:_sanitizePath(temp_path)
                    if safe_path then
                        os.execute(string.format('rm -rf "%s"', safe_path))
                    else
                        logger.err("BackupManager: Cannot clean temp dir - path sanitization failed:", err)
                    end
                end
            end
        end
    end
end

-- Safely remove temporary directory with sanitization
function Workspace:_removeTempDir(temp_dir)
    local safe_temp, err = self:_sanitizePath(temp_dir)
    if safe_temp then
        os.execute(string.format('rm -rf "%s"', safe_temp))
    else
        logger.err("BackupManager: Cannot remove temp dir - path sanitization failed:", err)
    end
end

return Workspace
