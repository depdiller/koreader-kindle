local FileStorage = require("koassistant_file_storage")
local lfs = require("libs/libkoreader-lfs")

-- Keep each rollback file on the same filesystem as its destination so
-- rollback only needs rename or unlink, even after an out-of-space write.
local function stageChatRestoreFile(path, suffix)
    local attrs, err, errno = lfs.symlinkattributes(path)
    if not attrs then
        if errno == 2 then return { path = path } end
        error(err, 0)
    end
    assert(attrs.mode == "file", "Cannot back up non-regular file: " .. path)
    local saved = path .. suffix
    assert(not lfs.symlinkattributes(saved), "Restore snapshot already exists: " .. saved)
    local input = assert(io.open(path, "rb"))
    local ok, copy_err = FileStorage.write(saved, function(write)
        while true do
            local block, read_err = input:read(65536)
            assert(not read_err, read_err)
            if not block then break end
            write(block)
        end
    end)
    input:close()
    assert(ok, copy_err)
    local touched, touch_err = lfs.touch(saved, attrs.access, attrs.modification)
    if not touched then
        FileStorage.remove(saved)
        error(touch_err, 0)
    end
    return { path = path, saved = saved }
end

local function finish(snapshot, discard)
    local recovery_errors = {}
    local ffiutil = require("ffi/util")
    for _, item in ipairs(snapshot) do
        if discard then
            if item.saved then FileStorage.remove(item.saved) end
        elseif item.saved then
            local restored, rename_err = os.rename(item.saved, item.path)
            if restored then
                ffiutil.fsyncDirectory(item.path)
            else
                recovery_errors[#recovery_errors + 1] = item.saved .. ": " .. tostring(rename_err)
            end
        else
            local removed, remove_err = FileStorage.remove(item.path)
            if removed then
                local directory = ffiutil.dirname(item.path)
                if lfs.attributes(directory, "mode") == "directory" then ffiutil.fsyncDirectory(directory) end
            else
                recovery_errors[#recovery_errors + 1] = item.path .. ": " .. tostring(remove_err)
            end
        end
    end
    return #recovery_errors > 0 and table.concat(recovery_errors, "; ") or nil
end

local function restoreLegacy(self, source, merge)
    local target = self.CHAT_DIR
    local previous = target .. ".restore-previous"
    if lfs.attributes(previous, "mode") then
        if lfs.attributes(target, "mode") then
            self:_removeTempDir(previous)
            if lfs.attributes(previous, "mode") then return nil, "Cannot remove previous chat directory" end
        else
            local recovered, err = os.rename(previous, target)
            if not recovered then return nil, err end
        end
    end
    if merge then return self:_copyDirectory(source, target) end

    local staged = target .. ".restore-tmp"
    self:_removeTempDir(staged)
    if lfs.attributes(staged, "mode") then return nil, "Cannot clear staged chat directory" end
    local copied, err = self:_copyDirectory(source, staged)
    if not copied then
        self:_removeTempDir(staged)
        return nil, err
    end

    if lfs.attributes(target, "mode") then
        local moved
        moved, err = os.rename(target, previous)
        if not moved then
            self:_removeTempDir(staged)
            return nil, err
        end
    end
    local moved
    moved, err = os.rename(staged, target)
    if not moved then
        if lfs.attributes(previous, "mode") then
            local recovered, recovery_err = os.rename(previous, target)
            if not recovered then err = recovery_err end
        end
        self:_removeTempDir(staged)
        return nil, err
    end
    self:_removeTempDir(previous)
    return true
end

return {
    stage = stageChatRestoreFile,
    finish = finish,
    legacy = restoreLegacy,
    exists = function(path) return lfs.attributes(path, "mode") == "file" end,
    suffix = function()
        return ".koassistant-restore-" .. os.time() .. "-" .. math.random(100000, 999999)
    end,
}
