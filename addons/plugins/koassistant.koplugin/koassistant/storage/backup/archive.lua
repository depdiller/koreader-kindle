local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

local Archive = {}

-- LuaJIT exposes a numeric wait status, while Lua 5.2 compatibility
-- builds return the boolean result and process termination details.
local function commandSucceeded(status, reason, code)
    return status == 0 or (status == true and reason == "exit" and code == 0)
end

-- Copy a single file
function Archive:_copyFile(src, dest)
    -- Sanitize paths before shell operation
    local safe_src, err_src = self:_sanitizePath(src)
    if not safe_src then
        logger.err("BackupManager: Source path sanitization failed:", err_src)
        return false, "Invalid source path: " .. err_src
    end

    local safe_dest, err_dest = self:_sanitizePath(dest)
    if not safe_dest then
        logger.err("BackupManager: Destination path sanitization failed:", err_dest)
        return false, "Invalid destination path: " .. err_dest
    end

    local staged = safe_dest .. ".koassistant-backup-partial"
    if commandSucceeded(os.execute(string.format('cp "%s" "%s"', safe_src, staged))) then
        local renamed, err = os.rename(staged, dest)
        if renamed then return true end
        logger.warn("BackupManager: Could not replace copied file:", err)
    end
    os.remove(staged)
    logger.warn("BackupManager: Failed to copy file: " .. src .. " -> " .. dest)
    return false, "Failed to copy file: " .. src
end

-- Copy directory recursively
function Archive:_copyDirectory(src, dest, filter)
    -- Create destination directory
    if not lfs.attributes(dest, "mode") then
        local success, err = lfs.mkdir(dest)
        if not success then
            logger.err("BackupManager: Failed to create directory: " .. dest)
            return false, "Failed to create directory: " .. dest
        end
    end

    -- Copy files
    for entry in lfs.dir(src) do
        if entry ~= "." and entry ~= ".." then
            local src_path = src .. "/" .. entry
            local dest_path = dest .. "/" .. entry
            local attr = lfs.attributes(src_path)

            if attr then
                if attr.mode == "file" then
                    -- Apply filter if provided
                    if not filter or filter(entry, src_path) then
                        if not self:_copyFile(src_path, dest_path) then
                            return false, "Failed to copy file: " .. src_path
                        end
                    end
                elseif attr.mode == "directory" then
                    -- Recursively copy subdirectory
                    local success, err_msg = self:_copyDirectory(src_path, dest_path, filter)
                    if not success then
                        return false, err_msg
                    end
                end
            end
        end
    end

    return true
end

-- Create tar.gz archive
function Archive:_createArchive(source_dir, archive_path)
    -- Sanitize paths before shell operation
    local safe_source, err_source = self:_sanitizePath(source_dir)
    if not safe_source then
        logger.err("BackupManager: Source directory sanitization failed:", err_source)
        return false, "Invalid source directory: " .. err_source
    end

    local safe_archive, err_archive = self:_sanitizePath(archive_path)
    if not safe_archive then
        logger.err("BackupManager: Archive path sanitization failed:", err_archive)
        return false, "Invalid archive path: " .. err_archive
    end

    -- Use tar to create compressed archive
    -- -czf: create, compress with gzip, file
    -- -C: change to directory
    -- Backup creation holds the backup lock. Reuse the staging name if a
    -- kill interrupts tar so partial archives do not accumulate by timestamp.
    local staged = (safe_archive:match("(.*/)") or "") .. ".koassistant-backup-partial"
    local cmd = string.format('tar -czf "%s" -C "%s" .', staged, safe_source)
    local error_message = "Failed to create archive (tar command failed)"
    if commandSucceeded(os.execute(cmd)) then
        local renamed, err = os.rename(staged, archive_path)
        if renamed then return true end
        error_message = "Failed to publish archive: " .. tostring(err)
    end
    os.remove(staged)
    logger.err("BackupManager: Failed to create archive: ", archive_path, error_message)
    return false, error_message
end

-- Extract tar.gz archive (can extract specific files or all files)
function Archive:_extractArchive(archive_path, dest_dir, specific_file)
    -- Sanitize paths before shell operation
    local safe_archive, err_archive = self:_sanitizePath(archive_path)
    if not safe_archive then
        logger.err("BackupManager: Archive path sanitization failed:", err_archive)
        return false, "Invalid archive path: " .. err_archive
    end

    local safe_dest, err_dest = self:_sanitizePath(dest_dir)
    if not safe_dest then
        logger.err("BackupManager: Destination directory sanitization failed:", err_dest)
        return false, "Invalid destination directory: " .. err_dest
    end

    -- Each extraction uses its own staging directory. Never clean up a
    -- directory owned by a different attempt.
    if not lfs.mkdir(dest_dir) then
        return false, "Failed to create extraction directory: " .. dest_dir
    end

    -- Use tar to extract
    -- -xzf: extract, uncompress with gzip, file
    -- -C: change to directory
    -- specific_file: optional, extract only this file (e.g., "manifest.json")
    local cmd = string.format('tar -xzf "%s" -C "%s"', safe_archive, safe_dest)
    local extracted
    if specific_file then
        -- KOAssistant creates archives from ".", yielding entries with "./".
        -- Also accept archives that store names without this prefix.
        extracted = commandSucceeded(os.execute(string.format('%s "./%s" 2>/dev/null', cmd, specific_file)))
            or commandSucceeded(os.execute(string.format('%s "%s" 2>&1', cmd, specific_file)))
    else
        extracted = commandSucceeded(os.execute(cmd))
    end

    if not extracted then
        self:_removeTempDir(dest_dir)
        logger.err("BackupManager: Failed to extract archive: " .. archive_path)
        return false, "Failed to extract archive (tar command failed)"
    end

    return true
end

return Archive
