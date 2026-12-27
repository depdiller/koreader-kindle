local ffi = require("ffi")
local History = require("koassistant_chat_history_manager")

local context = ...
local attributes = context.attributes
local book = context.book
local chat = context.chat
local doc_settings = context.doc_settings
local general = context.general
local injectFailure = context.injectFailure
local metadata_file = context.metadata_file
local open_file = context.open_file
local preload = context.preload
local read = context.read
local scratch = context.scratch
local staged = context.staged

-- Exercise the host tar and both LuaJIT process status conventions.
preload("json", {})
require("libs/libkoreader-lfs").mkdir = function(path) return ffi.C.mkdir(path, 448) == 0 end
local Backup = require("koassistant_backup_manager")
local archive_dir = scratch .. "/archive-source"
assert(ffi.C.mkdir(archive_dir, 448) == 0)
local manifest = assert(open_file(archive_dir .. "/manifest.json", "wb"))
assert(manifest:write("{}"))
assert(manifest:close())
local packed = scratch .. "/backup.koa"
assert(Backup:_createArchive(archive_dir, packed))
local unpacked = scratch .. "/unpacked"
assert(Backup:_extractArchive(packed, unpacked, "manifest.json"))
assert(read(unpacked .. "/manifest.json") == "{}")
local archive_before = read(packed)
local execute = os.execute
os.execute = function()
    local partial = assert(open_file(scratch .. "/.koassistant-backup-partial", "wb"))
    assert(partial:write("partial archive"))
    assert(partial:close())
    return nil, "exit", 3
end
assert(not Backup:_createArchive(archive_dir, packed))
os.execute = execute
assert(read(packed) == archive_before and not attributes(scratch .. "/.koassistant-backup-partial"))

local invalid = scratch .. "/invalid.koa"
local invalid_file = assert(open_file(invalid, "wb"))
assert(invalid_file:write("invalid archive"))
assert(invalid_file:close())
local failed_extract = scratch .. "/failed-extract"
assert(not Backup:_extractArchive(invalid, failed_extract))
assert(not attributes(failed_extract))
assert(not Backup:_copyFile(scratch .. "/missing", invalid) and read(invalid) == "invalid archive")

-- A failed configuration copy must restore the prior file using the same lock.
local function writeFixture(path, contents)
    local file = assert(open_file(path, "wb"))
    assert(file:write(contents))
    assert(file:close())
end
local archived_configs = archive_dir .. "/configs"
assert(ffi.C.mkdir(archived_configs, 448) == 0)
local archived_config = archived_configs .. "/configuration.lua"
writeFixture(archived_config, "old configuration")
local restore_point = scratch .. "/restore-point.koa"
assert(Backup:_createArchive(archive_dir, restore_point))
writeFixture(archived_config, "new configuration")
assert(Backup:_createArchive(archive_dir, packed))
local live_config = scratch .. "/configuration.lua"
writeFixture(live_config, "old configuration")
local lock_held, acquires, releases = false, 0, 0
local restore = setmetatable({ BACKUP_DIR = scratch, PLUGIN_DIR = scratch }, { __index = Backup })
function restore:_acquireLock()
    assert(not lock_held)
    lock_held, acquires = true, acquires + 1
    return true
end
function restore:_releaseLock()
    assert(lock_held)
    lock_held, releases = false, releases + 1
end
function restore:validateBackup()
    return { valid = true, manifest = { contents = { config_files = true } } }
end
function restore:createRestorePoint()
    return { success = true, backup_path = restore_point }
end
function restore:_copyFile(source, destination)
    assert(lock_held)
    if read(source) == "new configuration" then return false, "simulated copy failure" end
    return Backup._copyFile(self, source, destination)
end
local failed_restore = restore:restoreBackup(packed)
assert(not failed_restore.success and failed_restore.rolled_back and read(live_config) == "old configuration")
assert(acquires == 1 and releases == 1 and not lock_held)

-- Backups must include the currently open book and report failed chat writes.
local archived_chats = Backup:exportAllChatsToTable()
assert(archived_chats[book].chats.a and archived_chats[book].chat_count == 2)
require("json").decode = function()
    return {
        [book] = { chats = { restored = chat("restored") } },
        ["__GENERAL_CHATS__"] = { chats = { new = chat("new") } },
    }
end
local json_file = scratch .. "/koassistant_chats.json"
writeFixture(json_file, "{}")
local general_before_restore = read(general)
local metadata_before_restore = read(metadata_file)
injectFailure(staged(general), "write")
local imported, import_error = Backup:restoreChatsFromJSON(json_file, false)
io.open = open_file
assert(not imported and import_error:find("disk full", 1, true))
assert(read(general) == general_before_restore and read(metadata_file) == metadata_before_restore)
assert(doc_settings.data.koassistant_chats.a and not doc_settings.data.koassistant_chats.restored)
assert(Backup:restoreChatsFromJSON(json_file, true) and History:getGeneralChatById("new"))
assert(doc_settings.data.koassistant_chats.a and doc_settings.data.koassistant_chats.restored)

-- Reject a partial backup before publication, and release its lock for a retry.
local creating = setmetatable({ BACKUP_DIR = scratch, PLUGIN_DIR = scratch, SETTINGS_DIR = scratch },
    { __index = Backup })
creating._acquireLock, creating._releaseLock = restore._acquireLock, restore._releaseLock
injectFailure(function(path) return path:match("/manifest%.json%.koassistant%-tmp$") end, "close")
local incomplete = creating:createBackup{ include_configs = true }
io.open = open_file
assert(not incomplete.success and not lock_held)
function creating:_getTimestamp() return "20261203_000000" end
local complete = creating:createBackup{ include_configs = true }
assert(complete.success and creating:validateBackup(complete.backup_path).valid)
local complete_contents = read(complete.backup_path)
local automatic = creating:createRestorePoint()
assert(automatic.success and automatic.backup_path ~= complete.backup_path)
assert(read(complete.backup_path) == complete_contents)

return writeFixture
