local SQ3 = require("lua-ljsqlite3/init")

local context = ...
local install = context.install
local messages = context.messages
local noop = context.noop
local readFile = context.readFile
local scratch = context.scratch
local server = context.server
local statistics_only = context.statistics_only
local SyncService = context.SyncService
local transport = context.transport
local withDatabase = context.withDatabase
local writeFile = context.writeFile

-- Use the shipped Statistics entry point and schema with the shared SyncService.
-- A stale validator must trigger a new download and keep new pages from both devices.
local function testStatisticsSync()
    local stats_path = scratch .. "/statistics.sqlite3"
    local statistics = readFile(install .. "/plugins/statistics.koplugin/main.lua")
    local schema = assert(statistics:match("(local STATISTICS_DB_PAGE_STAT_DATA_SCHEMA.-)\nfunction ReaderStatistics:upgradeDB"))
    local sync = assert(statistics:match("(function ReaderStatistics:canSync%(%).-)%s+return ReaderStatistics%s*$"))
    local loadStatistics = assert(loadstring([[
        local SQ3, Device, SyncService, UIManager, InfoMessage, _, db_location, logger = ...
        local ReaderStatistics = {}
        local DB_SCHEMA_VERSION = 0
    ]] .. schema .. "\n" .. sync .. "\nreturn ReaderStatistics", "@assembled-statistics-sync"))
    local calls = 0
    local stats = loadStatistics(SQ3, require("device"), {
        sync = function(...)
            assert(select("#", ...) == 3, "Statistics changed its SyncService call")
            local target, path, merge = ...
            assert(target == server and path == stats_path and type(merge) == "function")
            calls = calls + 1
            return SyncService.sync(...)
        end,
    }, { show = noop, nextTick = function(_, callback) callback() end },
        require("ui/widget/infomessage"), require("gettext"), stats_path, require("logger"))

    local function statsFixture(path, new_page, duration)
        withDatabase(path, function(conn)
            stats:createDB(conn)
            conn:exec([[
                INSERT INTO book (id, title, authors, md5, pages, last_open)
                    VALUES (1, 'Fixture Book', 'Reader', 'fixture-md5', 100, 1);
                INSERT INTO page_stat_data VALUES (1, 1, 100, 5, 100);
            ]])
            if new_page then
                local stmt = conn:prepare("INSERT INTO page_stat_data VALUES (1, ?, 200, ?, 100)")
                stmt:bind(new_page, duration)
                stmt:step()
                stmt:close()
            end
        end)
        return path
    end

    local function expectStats(path, pages, duration)
        withDatabase(path, function(conn)
            local read, time = conn:rowexec("SELECT total_read_pages, total_read_time FROM book")
            assert(tonumber(read) == pages and tonumber(time) == duration, "Unexpected synced Statistics totals")
        end)
    end

    statsFixture(stats_path, 2, 10)
    statsFixture(stats_path .. ".sync")
    local first = statsFixture(scratch .. "/stats-first-download.sqlite3", 3, 20)
    local second = statsFixture(scratch .. "/stats-second-download.sqlite3", 3, 25)
    local original_base = readFile(stats_path .. ".sync")
    local statistics_requests = transport(stats_path, {
        { remote = first, upload_status = 412, on_upload = function(path)
            assert(path == stats_path and readFile(path .. ".sync") == original_base)
            expectStats(path, 3, 35)
        end },
        { remote = second, upload_status = 204, on_upload = function(path)
            assert(path == stats_path and readFile(path .. ".sync") == original_base)
            expectStats(path, 3, 40)
        end },
    })
    local reader = setmetatable({ settings = { sync_server = server, is_enabled = true } }, { __index = stats })
    reader:onSyncBookStats()
    local stats_gets, stats_puts = statistics_requests()
    assert(stats_gets == 2 and stats_puts == 2 and messages[#messages] == "Successfully synchronized.")
    expectStats(stats_path, 3, 40)
    expectStats(stats_path .. ".sync", 3, 40)
    if statistics_only then
        local accepted = scratch .. "/stats-accepted.sqlite3"
        writeFile(accepted, readFile(stats_path .. ".sync"))
        local repeated = transport(stats_path, {
            { remote = accepted, upload_status = 204, on_upload = function(path)
                assert(path == stats_path)
                expectStats(path, 3, 40)
                writeFile(accepted, readFile(path))
            end },
        })
        reader:onSyncBookStats()
        local replay_gets, replay_puts = repeated()
        assert(replay_gets == 1 and replay_puts == 1 and calls == 2)
        assert(messages[#messages] == "Successfully synchronized.")
        expectStats(stats_path, 3, 40)
        expectStats(stats_path .. ".sync", 3, 40)
        print("statistics\tinitial-success-after-412\t2\t2\t3")
        print("statistics\tidempotent-repeat\t1\t1\t3")
    end
    local lfs = require("libs/libkoreader-lfs")
    assert(not lfs.symlinkattributes(stats_path .. ".temp", "mode"))
    assert(not lfs.symlinkattributes(stats_path .. ".sync-stage", "mode"))
end

return testStatisticsSync
