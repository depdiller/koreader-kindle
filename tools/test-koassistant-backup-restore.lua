-- Run from an extracted KOReader AppImage with its own luajit.
-- KO_HOME must name a new /tmp/<run>/<case>/profile. The plugin source is read-only.
local source, scenario, expectation = arg[1], arg[2], arg[3]
assert(source and (scenario == "missing" or scenario == "mixed" or scenario == "partial"),
    "Usage: ./luajit test-koassistant-backup-restore.lua PLUGIN_DIR missing|mixed|partial [require-safe]")

require("setupkoenv")
local lfs = require("libs/libkoreader-lfs")
local profile = assert(os.getenv("KO_HOME"))
local run, parent = profile:match("^(/tmp/[^/]+)/([^/]+)/profile$")
assert(run and parent == scenario and lfs.symlinkattributes(run, "mode") == "directory"
    and lfs.symlinkattributes(run .. "/" .. parent, "mode") == "directory", "Refusing a non-temporary profile")
assert(lfs.mkdir(profile), "Refusing to reuse an existing profile")
package.path = source .. "/?.lua;" .. package.path

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
G_reader_settings = LuaSettings:open(profile .. "/settings.reader.lua")
G_reader_settings:saveSetting("chat_storage_version", 2)

local function write(path, contents)
    local file = assert(io.open(path, "wb"))
    assert(file:write(contents))
    assert(file:close())
end

local function read(path)
    local file = assert(io.open(path, "rb"))
    local contents = assert(file:read("*a"))
    assert(file:close())
    return contents
end

local settings_dir = DataStorage:getSettingsDir()
local settings_file = settings_dir .. "/koassistant_settings.lua"
local profile_plugin = profile .. "/plugins/koassistant.koplugin"
assert(lfs.mkdir(profile_plugin))
assert(lfs.mkdir(profile_plugin .. "/domains"))
assert(lfs.mkdir(profile_plugin .. "/behaviors"))
write(profile_plugin .. "/main.lua", "-- Marks the temporary plugin directory")
write(profile_plugin .. "/_meta.lua", read(source .. "/_meta.lua"))

local Backup = require("koassistant_backup_manager")
local DocSettings = require("docsettings")
local Storage = require("koassistant_file_storage")
local history = require("koassistant_chat_history_manager"):new()
local backup = Backup:new()
assert(backup.PLUGIN_DIR == profile_plugin and backup.SETTINGS_DIR == settings_dir)

local shelf = profile .. "/books"
assert(lfs.mkdir(shelf))
local present, missing = shelf .. "/present.txt", shelf .. "/missing.txt"
write(present, "First fixture book")
write(missing, "Second fixture book")

local locations = { "__GENERAL_CHATS__", "__MULTI_BOOK_CHATS__", present, missing }
local labels = {
    ["__GENERAL_CHATS__"] = "general", ["__MULTI_BOOK_CHATS__"] = "multi-book",
    [present] = "present-book", [missing] = "missing-book",
}

local function chatData(label, location)
    local id = label .. "-" .. labels[location]
    return {
        [id] = { id = id, document_path = location, timestamp = 42,
            messages = { { role = "assistant", content = id } } },
    }
end

local function seed(label)
    local features = { api_keys = { sample = label .. "-fake-key" }, backup_probe = label }
    assert(Storage.writeTable(settings_file, { features = features }))
    assert(Storage.writeTable(profile_plugin .. "/configuration.lua", { profile = label }))
    assert(Storage.writeTable(profile_plugin .. "/apikeys.lua", { sample = label .. "-file-fake-key" }))
    write(profile_plugin .. "/domains/probe.md", label)
    write(profile_plugin .. "/behaviors/probe.md", label)
    for _, location in ipairs(locations) do
        assert(history:restoreChats(location, chatData(label, location), false))
    end
end

local function chatFile(location)
    if location == "__GENERAL_CHATS__" then return history.GENERAL_CHAT_FILE, "chats" end
    if location == "__MULTI_BOOK_CHATS__" then return history.MULTI_BOOK_CHAT_FILE, "chats" end
    return assert(DocSettings:findSidecarFile(location)), "koassistant_chats"
end

local function chatId(location)
    local path, key = chatFile(location)
    local chats = assert(dofile(path)[key])
    local id, chat = next(chats)
    assert(id and not next(chats, id), "Expected one durable fixture chat")
    assert(chat.messages[1].content == id, "Expected durable message from the same chat")
    return id
end

seed("archive")
local archive = backup:createBackup {
    include_settings = true, include_api_keys = scenario ~= "mixed", include_configs = true,
    include_content = true, include_chats = true,
}
assert(archive.success, archive.error)
local contents = assert(backup:validateBackup(archive.backup_path).manifest).contents
assert(contents.settings and contents.config_files and contents.chats and contents.domains and contents.behaviors)
assert(contents.api_keys == (scenario ~= "mixed"))

seed("current")
local missing_metadata = chatFile(missing)
local missing_before = read(missing_metadata)
assert(os.remove(missing))

local originals = {}
if scenario == "partial" then
    for _, location in ipairs(locations) do
        local path = chatFile(location)
        originals[path] = read(path)
    end
    local book_metadata = chatFile(present)
    write(book_metadata .. ".old", missing_before)
    assert(lfs.touch(book_metadata, os.time() - 90))
    originals[book_metadata .. ".old"] = read(book_metadata .. ".old")
    originals[G_reader_settings.file] = read(G_reader_settings.file)
end

local options = {
    restore_settings = true, restore_api_keys = scenario ~= "mixed", restore_configs = scenario ~= "mixed",
    restore_content = scenario ~= "mixed", restore_chats = scenario ~= "mixed", merge_mode = false,
}
local open, restore = io.open, history.restoreChats
local attempts, failures, first, failed = 0, 0
if scenario == "partial" then
    local History = getmetatable(history)
    function History:restoreChats(location, restored, merge)
        attempts = attempts + 1
        if attempts ~= 2 then
            local ok, err = restore(self, location, restored, merge)
            if not first then
                assert(ok, err)
                assert(chatId(location) == "archive-" .. labels[location], "First chat must be durable before failure")
                first = location
            end
            return ok, err
        end
        failed = location
        local target = chatFile(location)
        local metadata_suffix = "/" .. DocSettings.getSidecarFilename(location) .. ".koassistant-tmp"
        io.open = function(path, mode)
            if mode == "wb" and (path == target .. ".koassistant-tmp"
                    or (location == present and path:sub(-#metadata_suffix) == metadata_suffix)) then
                failures = failures + 1
                return nil, "fixture disk full after first durable chat"
            end
            return open(path, mode)
        end
        local ok, result, err = pcall(restore, self, location, restored, merge)
        io.open = open
        if not ok then error(result) end
        return result, err
    end
end

local result = backup:restoreBackup(archive.backup_path, options)
getmetatable(history).restoreChats = restore
assert(io.open == open)
local restore_point
for _, item in ipairs(backup:listBackups()) do
    if item.is_restore_point then restore_point = assert(item.manifest).contents end
end
assert(restore_point, "Restore must create an automatic recovery point")
assert(not lfs.attributes(backup.LOCK_FILE), "Restore left a lock")

local function observe(key, value)
    print("BACKUP_RESTORE", scenario, key, tostring(value))
end
local warnings = table.concat(result.warnings or {}, " | ")
local features = assert(dofile(settings_file).features)
local key = features.api_keys and features.api_keys.sample
local index = history:getChatIndex()
observe("result", result.success)
observe("rolled-back", result.rolled_back)
observe("warnings", warnings)
observe("restore-point-chats", restore_point.chats)
observe("profile", features.backup_probe)
observe("settings-key", key)
observe("config", dofile(profile_plugin .. "/configuration.lua").profile)
observe("config-key", dofile(profile_plugin .. "/apikeys.lua").sample)
observe("domain", read(profile_plugin .. "/domains/probe.md"))
observe("behavior", read(profile_plugin .. "/behaviors/probe.md"))
observe("missing-sidecar-unchanged", read(missing_metadata) == missing_before)
for _, location in ipairs(locations) do observe("chat-" .. labels[location], chatId(location)) end
observe("index-present-book", assert(index[present]).chat_ids[1])
observe("index-missing-book", assert(index[missing]).chat_ids[1])
if scenario == "partial" then
    assert(failures > 0 and failed and first and failed ~= first, "Expected a real write failure after one commit")
    observe("write-failure-count", failures)
    observe("first-durable", labels[first])
    observe("failing-location", labels[failed])
    if expectation == "require-safe" then
        assert(not result.success, "BACKUP_PARTIAL_REPORTED_AS_SUCCESS")
        assert(result.rolled_back and not result.rollback_error, "BACKUP_PARTIAL_ROLLBACK_FAILED")
        for _, location in ipairs(locations) do
            assert(chatId(location) == "current-" .. labels[location], "BACKUP_PARTIAL_DISCARDED_CURRENT_CHAT")
        end
        for path, bytes in pairs(originals) do
            assert(read(path) == bytes, "BACKUP_PARTIAL_CHANGED_ORIGINAL_FILE: " .. path)
        end
        assert(index[present].chat_ids[1] == "current-present-book", "BACKUP_PARTIAL_RETAINED_STALE_INDEX")
        assert(features.backup_probe == "current" and key == "current-fake-key", "BACKUP_PARTIAL_CHANGED_SETTINGS")
        assert(read(profile_plugin .. "/domains/probe.md") == "current", "BACKUP_PARTIAL_CHANGED_CONTENT")
    end
elseif scenario == "missing" and expectation == "require-safe" then
    assert(result.success, result.error)
    assert(warnings:find("Skipped chats for missing document: " .. missing, 1, true), "BACKUP_MISSING_CHAT_SILENT")
    assert(read(missing_metadata) == missing_before, "BACKUP_SKIPPED_CHAT_CHANGED_METADATA")
elseif scenario == "mixed" and expectation == "require-safe" then
    assert(result.success, result.error)
    assert(key == "current-fake-key", "BACKUP_REPLACE_LOST_OPTED_OUT_KEY")
    assert(features.backup_probe == "archive", "BACKUP_SELECTED_SETTINGS_NOT_RESTORED")
    assert(dofile(profile_plugin .. "/apikeys.lua").sample == "current-file-fake-key", "BACKUP_REPLACE_CHANGED_KEY_FILE")
end
if expectation == "require-safe" then print("BACKUP_SAFE_OK", scenario) end
