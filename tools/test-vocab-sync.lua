local options = ...
local arg = type(options) == "table" and options.args or arg
local helper_dir = arg[0]:match("^(.*[/])") or "./"
local directory = helper_dir .. "test-vocab-sync/"
local function scenario(name, inputs)
    return assert(loadfile(directory .. name .. ".lua"))(inputs)
end

-- Run with the assembled koreader directory and an empty fixture directory.
local install, scratch = arg[1], arg[2]
local reset_only = arg[3] == "--reset-only"
local statistics_only = arg[3] == "--statistics-only"
assert(install and scratch, "Usage: luajit tools/test-vocab-sync.lua KOREADER_DIR FIXTURE_DIR")
package.path = install .. "/?.lua;" .. install .. "/common/?.lua;" .. package.path

local function noop() end
local ffi = require("ffi")
ffi.cdef[[
    void free(void*);
    int mkdir(const char*, unsigned int);
    int rmdir(const char*);
    void* opendir(const char*);
    int closedir(void*);
    long readlink(const char*, char*, unsigned long);
    int fork(void);
    int pipe(int*);
    long read(int, void*, unsigned long);
    long write(int, const void*, unsigned long);
    int close(int);
    int pause(void);
    int kill(int, int);
    int waitpid(int, int*, int);
    void _exit(int);
]]
local fs, preload, warnings = scenario("filesystem", {
    install = install, noop = noop, scratch = scratch,
})
local SQ3 = require("lua-ljsqlite3/init")
local DB = dofile(install .. "/plugins/vocabbuilder.koplugin/db.lua")
local withDatabase, fixture, expect = scenario("database", {
    DB = DB, scratch = scratch,
})

local conflict_source = scenario("merge", {
    DB = DB, expect = expect, fixture = fixture, scratch = scratch,
    withDatabase = withDatabase,
})
local readFile, writeFile, basename, messages, server, transport, run, SyncService, callbacks = scenario("transport", {
    DB = DB, expect = expect, fs = fs, install = install, noop = noop, preload = preload,
})
local testStatisticsSync = scenario("statistics", {
    install = install, messages = messages, noop = noop, readFile = readFile,
    scratch = scratch, server = server, statistics_only = statistics_only,
    SyncService = SyncService, transport = transport, withDatabase = withDatabase,
    writeFile = writeFile,
})
if statistics_only then
    testStatisticsSync()
    return
end

local hasTargetMarker, seedCache, withCache = scenario("cache", {
    fixture = fixture, readFile = readFile, run = run, transport = transport,
    warnings = warnings, withDatabase = withDatabase, writeFile = writeFile,
})
if arg[3] == "--mixed-versions" or arg[3] == "--transport-faults" then
    local mixed = arg[3] == "--mixed-versions"
    local helper = mixed and "test-vocab-mixed.lua" or "test-vocab-transports.lua"
    local execute = type(options) == "table" and options.transport or assert(loadfile(helper_dir .. helper))
    execute({
        mode = arg[4], shared = arg[5], scratch = scratch, install = install,
        ffi = ffi, sqlite = SQ3, fixture = fixture, withDatabase = withDatabase,
        readFile = readFile, writeFile = writeFile, expect = expect, run = run,
        transport = transport, seedCache = seedCache, hasTargetMarker = hasTargetMarker,
        server = server, warnings = warnings, preload = preload, noop = noop,
    })
    return
end

local setSchedule, all_resets_preserved, before_reset, after_reset = scenario("schedule", {
    fixture = fixture, hasTargetMarker = hasTargetMarker, readFile = readFile,
    reset_only = reset_only, run = run, scratch = scratch, seedCache = seedCache,
    transport = transport, warnings = warnings, withDatabase = withDatabase,
    writeFile = writeFile,
})
if reset_only then
    if not all_resets_preserved then
        io.stderr:write("SYNC_RESET_RESTORED_REMOTE_SCHEDULE\n")
        os.exit(1)
    end
    return
end

local http_second, plugin_merge = scenario("conflicts", {
    after_reset = after_reset, before_reset = before_reset, conflict_source = conflict_source,
    DB = DB, expect = expect, fixture = fixture, hasTargetMarker = hasTargetMarker,
    install = install, messages = messages, readFile = readFile, run = run, scratch = scratch,
    seedCache = seedCache, server = server, setSchedule = setSchedule, transport = transport,
    withCache = withCache, withDatabase = withDatabase, writeFile = writeFile,
})
scenario("cache-reads", {
    DB = DB, fixture = fixture, readFile = readFile, run = run, seedCache = seedCache, sqlite = SQ3,
    transport = transport, withDatabase = withDatabase, writeFile = writeFile,
})
scenario("groups", {
    DB = DB, fixture = fixture, messages = messages, plugin_merge = plugin_merge,
    readFile = readFile, run = run, scratch = scratch, seedCache = seedCache,
    transport = transport, withDatabase = withDatabase, writeFile = writeFile,
})
scenario("upload", {
    callbacks = callbacks, DB = DB, expect = expect, fixture = fixture, fs = fs,
    hasTargetMarker = hasTargetMarker, http_second = http_second, readFile = readFile,
    run = run, transport = transport, warnings = warnings, withCache = withCache,
    withDatabase = withDatabase, writeFile = writeFile,
})
local exhausted, unscoped = scenario("staging", {
    basename = basename, DB = DB, expect = expect, fixture = fixture,
    http_second = http_second, readFile = readFile, run = run, scratch = scratch,
    server = server, SyncService = SyncService, testStatisticsSync = testStatisticsSync,
    transport = transport, withCache = withCache, writeFile = writeFile,
})
-- Exercise both assembled transports, with the HTTP server interleaving two first syncs.
local http = {}
preload("socket.http", http)
preload("socket", { skip = function(n, ...) return select(n + 1, ...) end })
preload("socketutil", {
    set_timeout = noop,
    reset_timeout = noop,
    chainSinkWithProgressCallback = function(sink) return sink end,
})
preload("document/documentregistry", {})
scenario("schema", {
    DB = DB, expect = expect, fixture = fixture, run = run, transport = transport,
    withDatabase = withDatabase,
})

package.loaded["apps/cloudstorage/webdavapi"] = dofile(install .. "/frontend/apps/cloudstorage/webdavapi.lua")
preload("apps/cloudstorage/dropboxapi", dofile(install .. "/frontend/apps/cloudstorage/dropboxapi.lua"))

local function response(request, code, headers, body)
    if request.sink then
        if body then assert(request.sink(body)) end
        assert(request.sink(nil))
    end
    return 1, code, headers or {}, tostring(code)
end

local function requestBody(request)
    local chunks = {}
    for chunk in request.source do chunks[#chunks + 1] = chunk end
    return table.concat(chunks)
end

local dropbox = { type = "dropbox", url = "/книги", password = "fixture-token" }
local refresh_dropbox = { type = "dropbox", url = dropbox.url, address = "fixture-app:fixture-secret", password = "fixture-refresh" }
local not_found = '{"error":{".tag":"path","path":{".tag":"not_found"}}}'
local path_conflict = '{"error":{".tag":"path","path":{".tag":"conflict","conflict":{".tag":"file"}}}}'

scenario("services", {
    basename = basename, expect = expect, fixture = fixture, http = http,
    not_found = not_found, path_conflict = path_conflict, readFile = readFile,
    refresh_dropbox = refresh_dropbox, requestBody = requestBody, response = response,
    run = run, scratch = scratch, server = server, warnings = warnings,
    withDatabase = withDatabase, writeFile = writeFile,
})
scenario("validators", {
    basename = basename, dropbox = dropbox, exhausted = exhausted, fixture = fixture,
    http = http, http_second = http_second, readFile = readFile, requestBody = requestBody,
    response = response, run = run, server = server, SyncService = SyncService,
    unscoped = unscoped, writeFile = writeFile,
})
local notes, reader, ReaderUI, selection, original = scenario("notes", {
    DB = DB, fs = fs, install = install, preload = preload, withDatabase = withDatabase,
})
scenario("identity", {
    DB = DB, expect = expect, fixture = fixture, notes = notes, reader = reader,
    ReaderUI = ReaderUI, readFile = readFile, scratch = scratch, selection = selection,
    withDatabase = withDatabase, writeFile = writeFile,
})
scenario("sqlite", {
    DB = DB, notes = notes, original = original, withDatabase = withDatabase,
})
