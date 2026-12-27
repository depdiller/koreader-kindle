local ffi = require("ffi")

local context = ...
local basename = context.basename
local DB = context.DB
local expect = context.expect
local fixture = context.fixture
local http_second = context.http_second
local readFile = context.readFile
local run = context.run
local scratch = context.scratch
local server = context.server
local SyncService = context.SyncService
local testStatisticsSync = context.testStatisticsSync
local transport = context.transport
local withCache = context.withCache
local writeFile = context.writeFile

-- A separate process dies during staging. While it lives, its files stay intact.
local abandoned = fixture("abandoned-staging", { word = "my word" })
local stage_directory = abandoned .. ".sync-stage"
local ready = ffi.new("int[2]")
assert(ffi.C.pipe(ready) == 0)
local child = ffi.C.fork()
assert(child >= 0)
if child == 0 then
    ffi.C.close(ready[0])
    DB.withSyncFiles(abandoned, function(upload, _, income)
        writeFile(upload, "partial staging")
        writeFile(income .. "-wal", "SQLite sidecar from interrupted sync")
        writeFile(upload .. "-mj1234ABCD", "SQLite super-journal from interrupted sync")
        assert(ffi.C.write(ready[1], "s", 1) == 1)
        while true do ffi.C.pause() end
    end, DB.onSync, "test-target")
    ffi.C._exit(1)
end
ffi.C.close(ready[1])
local staged = ffi.C.read(ready[0], ffi.new("char[1]"), 1)
ffi.C.close(ready[0])
local entered = false
local competing = pcall(DB.withSyncFiles, abandoned, function() entered = true end, DB.onSync, "test-target")
assert(ffi.C.kill(child, 9) == 0 or staged == 0)
assert(ffi.C.waitpid(child, nil, 0) == child)
assert(staged == 1 and not competing and not entered)
assert(readFile(stage_directory .. "/" .. basename(abandoned)) == "partial staging")
assert(readFile(stage_directory .. "/download-wal") == "SQLite sidecar from interrupted sync")
assert(readFile(stage_directory .. "/" .. basename(abandoned) .. "-mj1234ABCD") == "SQLite super-journal from interrupted sync")
transport(abandoned, { { download_status = 404, upload_status = 201, expected = { word = "my word" } } })
assert(run(abandoned))
local lfs = package.loaded["libs/libkoreader-lfs"]
assert(not lfs.symlinkattributes(stage_directory, "mode"))
expect(abandoned .. ".sync", { word = "my word" })

-- The existing unscoped caller (Statistics) still gets its ordinary files and
-- replaces its own cache after the shared upload.
local unscoped = scratch .. "/legacy-unscoped.db"
writeFile(unscoped, "unchanged input")
writeFile(unscoped .. ".sync", "base")
transport(unscoped, { { remote = http_second, upload_status = 204 } })
SyncService.sync(server, unscoped, function(local_file, cache_file, income_file)
    assert(local_file == unscoped and cache_file == unscoped .. ".sync" and income_file == unscoped .. ".temp")
    assert(readFile(local_file) == "unchanged input" and readFile(cache_file) == "base")
    writeFile(local_file, readFile(income_file))
    return true
end, false)
assert(readFile(unscoped) == readFile(http_second))
assert(readFile(unscoped .. ".sync") == readFile(http_second))
assert(not io.open(unscoped .. ".temp", "rb"))


testStatisticsSync()

local exhausted = withCache("http-exhausted", { word = "base" }, { word = "base" })

return exhausted, unscoped
