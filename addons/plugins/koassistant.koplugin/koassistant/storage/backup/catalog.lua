local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

local Catalog = {}

-- Generate timestamp string for filenames
function Catalog:_getTimestamp()
    local now = os.date("*t")
    return string.format("%04d%02d%02d_%02d%02d%02d",
        now.year, now.month, now.day, now.hour, now.min, now.sec)
end

-- Get human-readable date string
function Catalog:_getDateString(timestamp)
    if timestamp then
        local t = os.date("*t", timestamp)
        return os.date("%Y-%m-%d %H:%M:%S", timestamp)
    end
    return os.date("%Y-%m-%d %H:%M:%S")
end

-- Get directory size recursively
function Catalog:_getDirectorySize(path)
    local total_size = 0

    if not lfs.attributes(path, "mode") then
        return 0
    end

    for entry in lfs.dir(path) do
        if entry ~= "." and entry ~= ".." then
            local full_path = path .. "/" .. entry
            local attr = lfs.attributes(full_path)

            if attr then
                if attr.mode == "file" then
                    total_size = total_size + attr.size
                elseif attr.mode == "directory" then
                    total_size = total_size + self:_getDirectorySize(full_path)
                end
            end
        end
    end

    return total_size
end

-- Get file size
function Catalog:_getFileSize(path)
    local attr = lfs.attributes(path)
    if attr and attr.mode == "file" then
        return attr.size
    end
    return 0
end

-- Format size in human-readable format
function Catalog:_formatSize(bytes)
    if bytes < 1024 then
        return string.format("%d B", bytes)
    elseif bytes < 1024 * 1024 then
        return string.format("%.1f KB", bytes / 1024)
    elseif bytes < 1024 * 1024 * 1024 then
        return string.format("%.1f MB", bytes / (1024 * 1024))
    else
        return string.format("%.1f GB", bytes / (1024 * 1024 * 1024))
    end
end

-- List all backups
function Catalog:listBackups()
    local backups = {}

    if not lfs.attributes(self.BACKUP_DIR, "mode") then
        return backups
    end

    for entry in lfs.dir(self.BACKUP_DIR) do
        if entry:match("%.koa$") then
            local backup_path = self.BACKUP_DIR .. "/" .. entry
            local attr = lfs.attributes(backup_path)

            if attr and attr.mode == "file" then
                -- Try to read manifest
                local validation = self:validateBackup(backup_path)
                local manifest = validation.valid and validation.manifest or nil

                local is_restore_point = entry:match("^koassistant_restore_point_")

                table.insert(backups, {
                    path = backup_path,
                    name = entry,
                    size = attr.size,
                    modified = attr.modification,
                    manifest = manifest,
                    is_restore_point = is_restore_point or false,
                })
            end
        end
    end

    -- Sort by modification time (newest first)
    table.sort(backups, function(a, b)
        return a.modified > b.modified
    end)

    return backups
end

-- Delete backup
function Catalog:deleteBackup(backup_path)
    if not lfs.attributes(backup_path, "mode") then
        return { success = false, error = "Backup file does not exist" }
    end

    local success, err = os.remove(backup_path)
    if not success then
        logger.err("BackupManager: Failed to delete backup: " .. backup_path)
        return { success = false, error = "Failed to delete backup: " .. (err or "unknown error") }
    end

    logger.info("BackupManager: Deleted backup: " .. backup_path)

    return { success = true }
end

-- Clean up old restore points (older than RESTORE_POINT_RETENTION_DAYS)
function Catalog:cleanupOldRestorePoints()
    local backups = self:listBackups()
    local current_time = os.time()
    local retention_seconds = self.RESTORE_POINT_RETENTION_DAYS * 24 * 60 * 60

    local deleted_count = 0

    for _, backup in ipairs(backups) do
        if backup.is_restore_point then
            local age = current_time - backup.modified
            if age > retention_seconds then
                local result = self:deleteBackup(backup.path)
                if result.success then
                    deleted_count = deleted_count + 1
                end
            end
        end
    end

    if deleted_count > 0 then
        logger.info("BackupManager: Cleaned up " .. deleted_count .. " old restore points")
    end

    return { success = true, deleted_count = deleted_count }
end

return Catalog
