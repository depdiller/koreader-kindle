local directory = (arg[0]:match("^(.*[/])") or "./") .. "test-koassistant-storage/"
local function scenario(name, inputs)
    return assert(loadfile(directory .. name .. ".lua"))(inputs)
end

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
local general, metadata_file = scenario("metadata", {
    app_directory = app_directory, attributes = attributes, chat = chat,
    doc_directory = doc_directory, doc_settings = doc_settings, injectFailure = injectFailure,
    modification_times = modification_times, open_file = open_file, read = read,
    staged = staged, util = util,
})
local notebook_before, features = scenario("cache", {
    attributes = attributes, book = book, doc_settings = doc_settings,
    injectFailure = injectFailure, open_file = open_file, read = read, scratch = scratch,
    staged = staged,
})
local writeFixture = scenario("archives", {
    attributes = attributes, book = book, chat = chat, doc_settings = doc_settings,
    general = general, injectFailure = injectFailure, metadata_file = metadata_file,
    open_file = open_file, preload = preload, read = read, scratch = scratch, staged = staged,
})
scenario("legacy", {
    attributes = attributes, book = book, doc_settings = doc_settings, features = features,
    notebook_before = notebook_before, read = read, scratch = scratch,
    writeFixture = writeFixture,
})
scenario("covers", {
    app_directory = app_directory, attributes = attributes, book = book,
    doc_directory = doc_directory, doc_settings = doc_settings, metadata_file = metadata_file,
    read = read, util = util,
})
print("KOAssistant storage: failure and retry checks passed")
