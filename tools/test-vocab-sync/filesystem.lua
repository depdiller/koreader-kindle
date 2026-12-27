local ffi = require("ffi")

local context = ...
local install = context.install
local noop = context.noop
local scratch = context.scratch

local fs = { active_staging = 0, stage_creations = 0, source_inode = 1 }
local staging_paths = {}
local function preload(name, value)
    package.preload[name] = function() return value end
end
preload("datastorage", { getDataDir = function() return install end, getSettingsDir = function() return scratch end })
preload("device", { canUseWAL = function() return false end })
preload("luadata", {
    open = function()
        return {
            has = function() return true end,
            readSetting = function() return { { word = "lookup only", book_title = "Fixture", time = 10 } } end,
        }
    end,
})
local warnings = {}
local function logWarning(_, message)
    table.insert(warnings, tostring(message))
end
preload("logger", { dbg = noop, warn = logWarning, err = logWarning })

preload("libs/libkoreader-lfs", {
    mkdir = function(path)
        assert(ffi.C.mkdir(path, 0x1C0) == 0, "could not create fixture staging")
        staging_paths[path] = true
        fs.active_staging = fs.active_staging + 1
        fs.stage_creations = fs.stage_creations + 1
        return true
    end,
    rmdir = function(path)
        assert(ffi.C.rmdir(path) == 0, "fixture staging leaked files")
        if staging_paths[path] then
            staging_paths[path] = nil
            fs.active_staging = fs.active_staging - 1
        end
        return true
    end,
    dir = function(path)
        local escaped_path = "'" .. path:gsub("'", "'\\''") .. "'"
        local handle = assert(io.popen("ls -1a " .. escaped_path))
        local files = {}
        for file in handle:lines() do files[#files + 1] = file end
        assert(handle:close())
        return function() return table.remove(files) end
    end,
    symlinkattributes = function(path, name)
        assert(name == "mode")
        if ffi.C.readlink(path, ffi.new("char[1]"), 1) >= 0 then return "link" end
        local directory = ffi.C.opendir(path)
        if directory ~= nil then
            assert(ffi.C.closedir(directory) == 0)
            return "directory"
        end
        local file = io.open(path, "rb")
        if file then
            file:close()
            return "file"
        end
    end,
    attributes = function(path, field)
        if path == "/book.epub" or path == "/other.epub" then
            local attributes = { mode = "file", dev = 1, ino = fs.source_inode, size = 100, modification = 1, change = 1 }
            return field and attributes[field] or attributes
        end
        local file, err, code = io.open(path, "rb")
        if field == "size" then assert(file, err) end
        if not file then return nil, err, code end -- LuaFileSystem reports errno on stat failure.
        local value = field == "size" and assert(file:seek("end")) or true
        assert(file:close())
        return value
    end,
})
preload("ffi/posix_h", true)

function ffi.loadlib(name)
    assert(name == "sqlite3")
    return ffi.load(ffi.os == "OSX" and "libsqlite3.dylib" or "libsqlite3.so.0")
end

return fs, preload, warnings
