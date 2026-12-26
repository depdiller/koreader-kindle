-- Run with the KOReader frontend, KOAssistant directory, and an empty fixture directory.
local frontend, plugin, scratch = arg[1], arg[2], arg[3]
assert(frontend and plugin and scratch,
    "Usage: luajit tools/test-koassistant-storage.lua FRONTEND KOASSISTANT_DIR FIXTURE_DIR")
package.path = frontend .. "/?.lua;" .. plugin .. "/?.lua;" .. package.path

local ffi = require("ffi")
ffi.cdef[[
    int mkdir(const char *path, unsigned int mode);
    void *opendir(const char *path);
    int closedir(void *dir);
]]
local function preload(name, value)
    package.preload[name] = function() return value end
end
local function noop() end
local modification_times = {}
local function attributes(path, key)
    local directory = ffi.C.opendir(path)
    local mode, size
    if directory ~= nil then
        ffi.C.closedir(directory)
        mode = "directory"
    else
        local file, err, errno = io.open(path, "rb")
        if not file then return nil, err, errno end
        size = file:seek("end")
        file:close()
        mode = "file"
    end
    if key == "mode" then return mode end
    if key == "modification" then return modification_times[path] end
    if not key then return { mode = mode, size = size } end
end

local doc_directory, app_directory = scratch .. "/doc", scratch .. "/central"
assert(ffi.C.mkdir(doc_directory, 448) == 0)
assert(ffi.C.mkdir(app_directory, 448) == 0)
preload("datastorage", {
    getDataDir = function() return scratch end,
    getSettingsDir = function() return scratch end,
    getHistoryDir = function() return scratch .. "/missing-history" end,
    getDocSettingsDir = function() return app_directory end,
    getDocSettingsHashDir = function() return scratch .. "/missing-hash" end,
})
preload("libs/libkoreader-lfs", {
    attributes = attributes,
    symlinkattributes = attributes,
    touch = function(path, _, modification)
        modification_times[path] = modification
        return true
    end,
})
preload("ffi/sha2", { md5 = function(value) return value end })
preload("logger", { dbg = noop, info = noop, warn = noop, err = noop })
preload("koassistant_gettext", function(value) return value end)
preload("koassistant_debug_utils", {})
local util = { makePath = noop }
function util.tableEquals(expected, actual)
    if type(expected) ~= "table" or type(actual) ~= "table" then return expected == actual end
    for key, value in pairs(expected) do
        if not util.tableEquals(value, actual[key]) then return false end
    end
    for key in pairs(actual) do
        if expected[key] == nil then return false end
    end
    return true
end
function util.writeToFile() error("DocSettings bypassed the checked writer") end
preload("util", util)
preload("ffi/util", {
    dirname = function(path) return path:match("^(.*)/[^/]+$") end,
    fsyncOpenedFile = function() return true end,
    fsyncDirectory = function() return true end,
    orderedPairs = pairs,
})

local LuaSettings = require("luasettings")
local DocSettings = require("docsettings")
local History = require("koassistant_chat_history_manager")
local ActionCache = require("koassistant_action_cache")
local Export = require("koassistant_export")
G_reader_settings = LuaSettings:wrap{ chat_storage_version = 2 }

local book = scratch .. "/book.epub"
assert(io.open(book, "wb")):close()
local doc_settings = DocSettings:extend{
    doc_sidecar_dir = doc_directory,
    dir_sidecar_dir = app_directory,
    sidecar_filename = "metadata.epub.lua",
    data = { doc_path = book, annotations = { "saved annotation" } },
    getCustomCoverFile = noop,
    getCustomMetadataFile = noop,
    purge = noop,
}
function DocSettings:getSidecarDir(_, location)
    location = location or G_reader_settings:readSetting("document_metadata_folder", "doc")
    return location == "doc" and doc_directory or app_directory
end
package.loaded["apps/reader/readerui"] = { instance = { document = { file = book }, doc_settings = doc_settings } }

local function read(path)
    local file = assert(io.open(path, "rb"))
    local contents = file:read("*a")
    file:close()
    return contents
end
local function chat(id)
    return { id = id, timestamp = 42, document_path = book, messages = { { role = "assistant", content = id } } }
end
local open_file = io.open
local function injectFailure(target, fault)
    io.open = function(path, mode)
        local file, err, errno = open_file(path, mode)
        if not file or mode ~= "wb" or not target(path) then return file, err, errno end
        return {
            write = function(_, ...)
                if fault == "write" then
                    file:write("partial")
                    return nil, "disk full"
                end
                return file:write(...)
            end,
            flush = function() return file:flush() end,
            close = function()
                local ok, close_err = file:close()
                if fault == "close" then return nil, "disk full" end
                return ok, close_err
            end,
        }
    end
end
local function staged(path)
    return function(candidate) return candidate == path .. ".koassistant-tmp" end
end

assert(History:saveGeneralChat(chat("a")) == "a")
local general = History.GENERAL_CHAT_FILE
local before = read(general)
injectFailure(staged(general), "write")
assert(not History:saveGeneralChat(chat("b")))
assert(not History:updateGeneralChat("a", { starred = true }))
io.open = open_file
assert(read(general) == before and not attributes(general .. ".koassistant-tmp"))
assert(History:saveGeneralChat(chat("b")) == "b")
assert(History:deleteGeneralChat("a") and not History:getGeneralChatById("a"))

-- Run the real DocSettings:flush, including its alternate location fallback.
assert(History:saveChatToDocSettings(nil, chat("a")) == "a")
local metadata_file = doc_directory .. "/metadata.epub.lua"
local metadata_write, backup = util.writeToFile, LuaSettings.backup
local metadata_before = read(metadata_file)
injectFailure(function(path) return path:find("metadata.epub.lua.koassistant-tmp", 1, true) end, "close")
assert(not History:saveChatToDocSettings(nil, chat("b")))
io.open = open_file
assert(read(metadata_file) == metadata_before and dofile(metadata_file).annotations[1] == "saved annotation")
assert(doc_settings.data.koassistant_chats.a and not doc_settings.data.koassistant_chats.b)
assert(util.writeToFile == metadata_write and LuaSettings.backup == backup)
assert(not attributes(metadata_file .. ".koassistant-tmp"))

-- The 60-second backup policy keeps the prior good metadata readable.
local metadata_backup = metadata_file .. ".old"
modification_times[metadata_file] = os.time() - 61
assert(History:saveChatToDocSettings(nil, chat("b")) == "b")
assert(read(metadata_backup) == metadata_before)
assert(dofile(metadata_file).koassistant_chats.b)
metadata_before = read(metadata_file)
local backup_before = read(metadata_backup)
injectFailure(function(path)
    return path == metadata_backup .. ".koassistant-tmp"
        or path == app_directory .. "/metadata.epub.lua.koassistant-tmp"
end, "write")
assert(not History:saveChatToDocSettings(nil, chat("c")))
io.open = open_file
assert(read(metadata_file) == metadata_before and read(metadata_backup) == backup_before)

local original_id = "1706889600_847291"
local existing_chat = chat(original_id)
local legacy_chat = chat(original_id)
legacy_chat.messages[1].content = "Legacy conversation"
local another_legacy_chat = chat(original_id)
another_legacy_chat.messages[1].content = "Different legacy conversation"
local chat_without_collision = chat("1706889600_847292")
assert(History:saveMultiBookChat(existing_chat) == original_id)
assert(History:importLegacyChats("__MULTI_BOOK_CHATS__", { legacy_chat, another_legacy_chat, chat_without_collision }))
assert(History:importLegacyChats("__MULTI_BOOK_CHATS__", { chat_without_collision, another_legacy_chat, legacy_chat }))
assert(History:getMultiBookChatById(original_id).messages[1].content == original_id)
local remapped_chat = History:getMultiBookChatById(original_id .. "_v1_1")
assert(remapped_chat.id == original_id .. "_v1_1" and remapped_chat.messages[1].content == "Legacy conversation")
assert(History:getMultiBookChatById(original_id .. "_v1_2").messages[1].content == "Different legacy conversation")
assert(not History:getMultiBookChatById(original_id .. "_v1_3"))
assert(History:getMultiBookChatById(chat_without_collision.id))

local response = "\nFirst\n]] ]==] ]==========]\0last\n"
assert(ActionCache.set(book, "recap", response))
assert(ActionCache.get(book, "recap").result == response)
local cache_file = ActionCache.getPath(book)
local cache_before = read(cache_file)
local load_file = dofile
local cache_reads = 0
dofile = function(path)
    if path == cache_file then cache_reads = cache_reads + 1 end
    return load_file(path)
end
local artifacts = ActionCache.getAvailableArtifacts(book)
dofile = load_file
assert(#artifacts == 1 and artifacts[1].key == "recap" and cache_reads == 1)
injectFailure(staged(cache_file), "write")
assert(not ActionCache.set(book, "xray_simple", "Second"))
io.open = open_file
assert(read(cache_file) == cache_before and not attributes(cache_file .. ".koassistant-tmp"))
assert(G_reader_settings.data.koassistant_artifact_index[book].count == 1)

assert(ActionCache.setXrayCache(book, "Main X-Ray"))
assert(ActionCache.set(book, "xray", "Action X-Ray"))
assert(ActionCache.setWikiEntry(book, "characters", "Dara", "Wiki for Dara"))
cache_before = read(cache_file)
injectFailure(staged(cache_file), "close")
assert(not ActionCache.clearArtifact(book, ActionCache.XRAY_CACHE_KEY))
io.open = open_file
assert(read(cache_file) == cache_before)
assert(ActionCache.clearArtifact(book, ActionCache.XRAY_CACHE_KEY))
assert(not ActionCache.getXrayCache(book) and not ActionCache.get(book, "xray"))
assert(#ActionCache.getWikiEntries(book) == 0 and ActionCache.get(book, "recap"))

G_reader_settings:saveSetting("document_metadata_folder", "dir")
assert(ActionCache.hasCacheFile(book)) -- Still at the previous metadata location.
local remove_file = os.remove
os.remove = function(path)
    if path == cache_file then return nil, "read-only sidecar", 13 end
    return remove_file(path)
end
assert(not ActionCache.clearAll(book))
assert(G_reader_settings.data.koassistant_artifact_index[book].count == 1)
os.remove = remove_file
assert(ActionCache.clearAll(book) and not ActionCache.hasCacheFile(book))
assert(not G_reader_settings.data.koassistant_artifact_index[book])

assert(ActionCache.setUserAliases(book, { term = { add = { "alias" } } }))
local alias_file = ActionCache.getUserAliasesPath(book)
injectFailure(staged(alias_file), "close")
assert(not ActionCache.setUserAliases(book, { term = { add = { "new alias" } } }))
io.open = open_file
assert(ActionCache.getUserAliases(book).term.add[1] == "alias")

local export = scratch .. "/chat.txt"
assert(Export.saveToFile("Prior export", export))
injectFailure(staged(export), "close")
assert(not Export.saveToFile("Replacement", export))
io.open = open_file
assert(read(export) == "Prior export" and not attributes(export .. ".koassistant-tmp"))
local Pinned = require("koassistant_pinned_manager")
local conflicting_delimiters = "\n"
for width = 2, 10 do conflicting_delimiters = conflicting_delimiters .. "]" .. string.rep("=", width) .. "]" end
assert(Pinned.addPin(Pinned.GENERAL_KEY, { id = "first", result = conflicting_delimiters }))
local pinned = Pinned.GENERAL_PINNED_FILE
local pinned_before = read(pinned)
injectFailure(staged(pinned), "write")
assert(not Pinned.addPin(Pinned.GENERAL_KEY, { id = "second", result = "New pin" }))
io.open = open_file
assert(Pinned.getGeneralPinned()[1].result == conflicting_delimiters and read(pinned) == pinned_before)

local Notebook = require("koassistant_notebook")
G_reader_settings:saveSetting("document_metadata_folder", "doc")
assert(Notebook.create(book))
local notebook = Notebook.getPath(book)
assert(Notebook.append(notebook, "Entry"))
local notebook_before = read(notebook)
local vault = scratch .. "/koassistant_notebooks"
assert(ffi.C.mkdir(vault, 448) == 0)
local target = vault .. "/" .. Notebook.generateFilename(book)
local features = { notebook_save_location = "central" }
G_reader_settings:saveSetting("features", features)
G_reader_settings:saveSetting("koassistant_notebook_index", { [book] = { size = #notebook_before } })
injectFailure(staged(target), "close")
local moved, failed = Notebook.migrateAll("sidecar", "central", features)
io.open = open_file
assert(moved == 0 and failed == 1 and not attributes(target) and read(notebook) == notebook_before)
assert(Notebook.getPath(book) == notebook and Notebook.getStats(book).migration_source == notebook)
moved, failed = Notebook.migrateAll("central", "central", features)
assert(moved == 1 and failed == 0 and not attributes(notebook))
assert(read(Notebook.getPath(book)):find(notebook_before, 1, true))
assert(doc_settings.data.koassistant_notebook_ref.filename == Notebook.getStats(book).filename)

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

-- Replacing legacy chats must keep the original directory through copy and rename failures.
local live_legacy = scratch .. "/live-legacy"
assert(ffi.C.mkdir(live_legacy, 448) == 0)
writeFixture(live_legacy .. "/old.lua", "old chat")
local legacy = setmetatable({ CHAT_DIR = live_legacy }, { __index = Backup })
function legacy:_copyDirectory(_, dest)
    assert(ffi.C.mkdir(dest, 448) == 0)
    writeFixture(dest .. "/new.lua", self.fail and "partial" or "new chat")
    if self.fail then return nil, "simulated copy failure" end
    return true
end
legacy.fail = true
assert(not legacy:_restoreLegacyChats("archive", false))
assert(read(live_legacy .. "/old.lua") == "old chat" and not attributes(live_legacy .. ".restore-tmp"))
legacy.fail = false
local rename = os.rename
os.rename = function(source, target)
    if source == live_legacy .. ".restore-tmp" then return nil, "simulated rename failure" end
    return rename(source, target)
end
assert(not legacy:_restoreLegacyChats("archive", false))
os.rename = rename
assert(read(live_legacy .. "/old.lua") == "old chat" and not attributes(live_legacy .. ".restore-previous"))
assert(os.rename(live_legacy, live_legacy .. ".restore-previous"))
local legacy_history = setmetatable({ CHAT_DIR = live_legacy }, { __index = History })
legacy_history:ensureChatDirectory()
assert(read(live_legacy .. "/old.lua") == "old chat")
assert(legacy:_restoreLegacyChats("archive", false))
assert(read(live_legacy .. "/new.lua") == "new chat" and not attributes(live_legacy .. "/old.lua"))

-- Two index entries may adopt the same vault file. Each must get its own sidecar.
local second_book = scratch .. "/other.epub"
local second_directory = scratch .. "/other-sdr"
assert(ffi.C.mkdir(second_directory, 448) == 0)
local second_settings = doc_settings:extend{
    doc_sidecar_dir = second_directory,
    data = { doc_path = second_book },
}
local get_sidecar_dir = DocSettings.getSidecarDir
function DocSettings:getSidecarDir(path, location)
    if path == second_book then return second_directory end
    return get_sidecar_dir(self, path, location)
end
function DocSettings:open(path)
    assert(path == second_book)
    return second_settings
end
local migrated = Notebook.getPath(book)
local entry = G_reader_settings:readSetting("koassistant_notebook_index")[book]
G_reader_settings:saveSetting("koassistant_notebook_index", { [book] = entry, [second_book] = { filename = entry.filename } })
G_reader_settings:saveSetting("features", {})
moved, failed = Notebook.migrateAll("central", "sidecar", features)
assert(moved == 2 and failed == 0 and not attributes(migrated))
assert(read(Notebook.getPath(book)) == notebook_before and read(Notebook.getPath(second_book)) == notebook_before)

-- A failed custom cover copy must leave the source and previously published copy intact.
local ffiutil = require("ffi/util")
local alternate_cover = app_directory .. "/cover.png"
local active_cover = doc_directory .. "/cover.png"
assert(Export.saveToFile("Custom cover", alternate_cover))
assert(Export.saveToFile("Existing cover", active_cover))
function doc_settings:getCustomCoverFile(reset)
    if not reset and attributes(alternate_cover) then return alternate_cover end
end
function util.splitFilePathName(path) return path:match("(.*/)([^/]+)") end
ffiutil.copyFile = function(source, target, sync)
    assert(source == alternate_cover and target == active_cover .. ".copy-tmp" and sync)
    assert(Export.saveToFile("Partial copy", target))
    return "disk full"
end
assert(require("koassistant_file_storage").writeDocumentSettings(doc_settings, doc_settings.data))
assert(read(alternate_cover) == "Custom cover" and read(active_cover) == "Existing cover")
assert(not attributes(active_cover .. ".copy-tmp"))
ffiutil.copyFile = function(source, target)
    assert(Export.saveToFile(read(source), target))
end
local sync_dir = ffiutil.fsyncDirectory
ffiutil.fsyncDirectory = function(path)
    if path == active_cover then return false, "Cannot sync destination directory" end
    return sync_dir(path)
end
assert(require("koassistant_file_storage").writeDocumentSettings(doc_settings, doc_settings.data))
assert(read(alternate_cover) == "Custom cover")
ffiutil.fsyncDirectory = sync_dir
assert(require("koassistant_file_storage").writeDocumentSettings(doc_settings, doc_settings.data))
assert(not attributes(alternate_cover) and read(active_cover) == "Custom cover")

local active_metadata = doc_directory .. "/custom_metadata.lua"
assert(Export.saveToFile("Custom metadata", active_metadata))
function DocSettings:open(path)
    assert(path == book)
    return doc_settings
end
function DocSettings:hasSidecarFile() return true end
function DocSettings:findCustomCoverFile() return active_cover end
function DocSettings:findCustomMetadataFile() return active_metadata end
function doc_settings:flush(_, no_custom_metadata)
    assert(no_custom_metadata)
    return doc_directory
end
function doc_settings:purge(keep, parts)
    assert(keep == metadata_file and parts.doc_settings)
    assert(not parts.custom_cover_file and not parts.custom_metadata_file)
end
ffiutil.copyFile = function() error("Copied a sidecar onto itself") end
DocSettings.updateLocation(book, book)
assert(read(active_cover) == "Custom cover" and read(active_metadata) == "Custom metadata")

print("KOAssistant storage: failure and retry checks passed")
