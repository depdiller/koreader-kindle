local dump = require("dump")
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")

local FileStorage = {}
local temporary_suffix = ".koassistant-tmp"
local ENOENT = 2

function FileStorage.remove(path)
    local removed, err, errno = os.remove(path)
    if removed or errno == ENOENT then return true end
    return nil, err
end

-- All KOAssistant writers run synchronously in the UI process. A fixed sibling
-- lets the next write reuse the staging name if the process was interrupted.
function FileStorage.write(path, body)
    local temporary = path .. temporary_suffix
    local removed, remove_err = FileStorage.remove(temporary)
    if not removed then return nil, remove_err end

    local file, err = io.open(temporary, "wb")
    if not file then return nil, err end

    local ok, write_err = pcall(function()
        body(function(...)
            assert(file:write(...))
        end)
        assert(file:flush())
        assert(ffiutil.fsyncOpenedFile(file))
    end)
    local closed, close_err = file:close()
    if ok and closed then
        ok, write_err = os.rename(temporary, path)
        if ok then
            ffiutil.fsyncDirectory(path)
            return true
        end
    end
    FileStorage.remove(temporary)
    return nil, write_err or close_err
end

function FileStorage.writeTable(path, data)
    return FileStorage.write(path, function(write)
        write("return ", dump(data), "\n")
    end)
end

-- Follow LuaSettings:backup's age threshold. Copy the old primary without
-- moving it so a failed backup or replacement leaves the primary readable.
function FileStorage.backup(path, always)
    if always then
        if not lfs.attributes(path, "mode") then return true end
    else
        local mtime = lfs.attributes(path, "modification")
        if not mtime or mtime >= os.time() - 60 then return true end
    end
    local source, err = io.open(path, "rb")
    if not source then return nil, err end
    local ok, backup_err = FileStorage.write(path .. ".old", function(write)
        while true do
            local chunk, read_err = source:read(65536)
            assert(not read_err, read_err)
            if not chunk then break end
            write(chunk)
        end
    end)
    source:close()
    return ok, backup_err
end

-- Preserve DocSettings location selection and sidecar migration. For this flush
-- only, stage the new snapshot before replacing the current metadata file.
function FileStorage.writeDocumentSettings(doc_settings, data, keep_custom_metadata)
    local LuaSettings = require("luasettings")
    local util = require("util")
    local write_to_file = util.writeToFile
    local backup = LuaSettings.backup
    local write_err
    local function isMetadataFile(file)
        local filename = doc_settings.sidecar_filename
        if not filename then return false end
        for _, name in ipairs({ "doc_sidecar_dir", "dir_sidecar_dir", "hash_sidecar_dir" }) do
            local directory = doc_settings[name]
            if directory and file == directory .. "/" .. filename then return true end
        end
        return false
    end
    function LuaSettings:backup(file)
        if isMetadataFile(file) then return end -- The staged writer rotates the backup.
        return backup(self, file)
    end
    function util.writeToFile(serialized, file, force_flush, lua_dofile_ready, directory_updated)
        if not isMetadataFile(file) then
            return write_to_file(serialized, file, force_flush, lua_dofile_ready, directory_updated)
        end
        local backed_up, backup_err = FileStorage.backup(file)
        if not backed_up then
            write_err = backup_err
            return nil
        end
        local ok, err = FileStorage.write(file, function(write)
            write("return ", serialized, "\n")
        end)
        write_err = err
        return ok
    end
    local ok, location = pcall(doc_settings.flush, doc_settings, data, keep_custom_metadata)
    util.writeToFile = write_to_file
    LuaSettings.backup = backup
    if not ok then return nil, location end
    return location, write_err
end

return FileStorage
