local logger = require("logger")
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local Device = require("device")

local USER_FILES = { "apikeys.lua", "configuration.lua", "custom_actions.lua" }
local USER_DIRS = { "behaviors", "domains" }
local mv_bin = Device:isAndroid() and "/system/bin/mv" or "/bin/mv"
local cp_bin = Device:isAndroid() and "/system/bin/cp" or "/bin/cp"

--- Verify that an extracted plugin directory is valid
--- @param staging_dir string Path to the extracted plugin directory
--- @param expected_version string Expected version string from the release
--- @return boolean success, string|nil error_msg
local function verifyExtractedPlugin(staging_dir, expected_version)
    -- Check _meta.lua exists
    local meta_path = staging_dir .. "/_meta.lua"
    if lfs.attributes(meta_path, "mode") ~= "file" then
        return false, "_meta.lua not found in extracted plugin"
    end

    -- Check main.lua exists
    if lfs.attributes(staging_dir .. "/main.lua", "mode") ~= "file" then
        return false, "main.lua not found in extracted plugin"
    end

    -- Load and verify version
    local load_ok, loaded_meta = pcall(dofile, meta_path)
    if not load_ok then
        return false, "Failed to load _meta.lua: " .. tostring(loaded_meta)
    end

    if not loaded_meta or not loaded_meta.version then
        return false, "_meta.lua does not contain version"
    end

    if loaded_meta.version ~= expected_version then
        return false, "Version mismatch: expected " .. expected_version .. ", got " .. loaded_meta.version
    end

    return true
end

--- Preserve user-owned files from the current plugin directory
--- @param src_dir string Current plugin directory
--- @param preserve_dir string Temporary directory to hold user files
--- @return boolean success, string|nil error_msg
local function preserveUserFiles(src_dir, preserve_dir)
    lfs.mkdir(preserve_dir)
    if lfs.attributes(preserve_dir, "mode") ~= "directory" then
        return false, "Failed to create preserve directory"
    end

    for _idx, filename in ipairs(USER_FILES) do
        local src_path = src_dir .. "/" .. filename
        if lfs.attributes(src_path, "mode") == "file" then
            local err = ffiutil.copyFile(src_path, preserve_dir .. "/" .. filename)
            if err then
                logger.warn("UpdateChecker: failed to preserve", filename, ":", err)
            end
        end
    end

    for _idx, dirname in ipairs(USER_DIRS) do
        local src_path = src_dir .. "/" .. dirname
        if lfs.attributes(src_path, "mode") == "directory" then
            local ret = ffiutil.execute(cp_bin, "-r", src_path, preserve_dir .. "/" .. dirname)
            if ret ~= 0 then
                logger.warn("UpdateChecker: failed to preserve directory", dirname)
            end
        end
    end

    return true
end

--- Restore user-owned files into the newly installed plugin directory
--- Non-fatal: plugin works even if user files aren't restored
--- @param preserve_dir string Directory containing preserved user files
--- @param target_dir string New plugin directory
--- @return boolean success, string|nil error_msg
local function restoreUserFiles(preserve_dir, target_dir)
    if lfs.attributes(preserve_dir, "mode") ~= "directory" then
        return false, "Preserve directory not found"
    end

    for _idx, filename in ipairs(USER_FILES) do
        local src_path = preserve_dir .. "/" .. filename
        if lfs.attributes(src_path, "mode") == "file" then
            local ret = ffiutil.execute(mv_bin, src_path, target_dir .. "/" .. filename)
            if ret ~= 0 then
                -- Fallback: try copy + delete
                local err = ffiutil.copyFile(src_path, target_dir .. "/" .. filename)
                if not err then
                    os.remove(src_path)
                else
                    logger.warn("UpdateChecker: failed to restore", filename)
                end
            end
        end
    end

    for _idx, dirname in ipairs(USER_DIRS) do
        local src_path = preserve_dir .. "/" .. dirname
        if lfs.attributes(src_path, "mode") == "directory" then
            local target_path = target_dir .. "/" .. dirname
            -- Remove target if it exists (shouldn't for user dirs, but be safe)
            if lfs.attributes(target_path, "mode") == "directory" then
                ffiutil.purgeDir(target_path)
            end
            local ret = ffiutil.execute(mv_bin, src_path, target_path)
            if ret ~= 0 then
                logger.warn("UpdateChecker: failed to restore directory", dirname)
            end
        end
    end

    return true
end

--- Find an available backup directory path (handles collisions from leftover backups)
--- @param base_path string Base path for the backup directory
--- @return string available_path
local function findAvailableBackupPath(base_path)
    if lfs.attributes(base_path, "mode") ~= "directory" then
        return base_path
    end

    -- Try numbered suffixes
    for i = 2, 10 do
        local numbered_path = base_path .. "_" .. i
        if lfs.attributes(numbered_path, "mode") ~= "directory" then
            return numbered_path
        end
    end

    -- Last resort: purge the original and reuse it
    logger.warn("UpdateChecker: too many leftover backups, purging", base_path)
    ffiutil.purgeDir(base_path)
    return base_path
end

return {
    verify = verifyExtractedPlugin,
    preserve = preserveUserFiles,
    restore = restoreUserFiles,
    backupPath = findAvailableBackupPath,
    move = mv_bin,
}
