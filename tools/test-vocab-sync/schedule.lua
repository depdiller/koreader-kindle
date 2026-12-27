local ffi = require("ffi")

local context = ...
local fixture = context.fixture
local hasTargetMarker = context.hasTargetMarker
local readFile = context.readFile
local reset_only = context.reset_only
local run = context.run
local scratch = context.scratch
local seedCache = context.seedCache
local transport = context.transport
local warnings = context.warnings
local withDatabase = context.withDatabase
local writeFile = context.writeFile

local function reviewSchedule(path)
    return withDatabase(path, function(conn)
        local due, reviews, streak, review_time = conn:rowexec([[
            SELECT due_time, review_count, streak_count, review_time FROM vocabulary WHERE word = 'word'
        ]])
        return table.concat({ tonumber(due), tonumber(reviews), tonumber(streak), tonumber(review_time) }, "\t")
    end)
end

local function expectSchedule(path, expected, message)
    assert(reviewSchedule(path) == table.concat(expected, "\t"),
        message or "Sync did not preserve the complete review schedule")
end

local function setSchedule(path, due, reviews, streak, review_time)
    withDatabase(path, function(conn)
        local stmt = conn:prepare([[
            UPDATE vocabulary SET due_time = ?, review_count = ?, streak_count = ?, review_time = ? WHERE word = 'word'
        ]])
        stmt:bind(due, reviews, streak, review_time):step()
        stmt:close()
    end)
end

local before_reset = { 3000, 4, 3, 500 }
local after_reset = { 1000, 0, 0, 500 }
local all_resets_preserved = true
for _, first in ipairs({ "reset device", "unchanged device" }) do
    local suffix = first:gsub(" ", "-")
    local remote = fixture("reset-remote-" .. suffix, { word = "base" })
    setSchedule(remote, unpack(before_reset))

    local function newDevice(name)
        local directory = scratch .. "/reset-" .. name .. "-" .. suffix
        assert(ffi.C.mkdir(directory, 0x1C0) == 0)
        local path = directory .. "/vocabulary_builder.sqlite3"
        writeFile(path, readFile(remote))
        seedCache(path, remote)
        return path
    end

    local device_a, device_b = newDevice("a"), newDevice("b")
    setSchedule(device_a, unpack(after_reset))

    local attempt = 0
    local reset_preserved = true
    local function syncSchedule(path, expected)
        attempt = attempt + 1
        local uploaded = scratch .. "/reset-upload-" .. suffix .. "-" .. attempt .. ".db"
        local snapshot = transport(path, { {
            remote = remote, upload_status = 204, expected = { word = "base" },
            on_upload = function(staged)
                if reset_only then
                    writeFile(uploaded, readFile(staged))
                else
                    expectSchedule(staged, expected, "SYNC_RESET_RESTORED_REMOTE_SCHEDULE")
                end
                writeFile(remote, readFile(staged))
            end,
        } })
        assert(run(path), warnings[#warnings] or "Review schedule sync failed")
        local downloads, uploads = snapshot()
        assert(downloads == 1 and uploads == 1)
        local schedule = reviewSchedule(path)
        assert(reviewSchedule(path .. ".sync") == schedule and reviewSchedule(remote) == schedule,
            "The committed review schedule differs from the accepted upload")
        assert(not hasTargetMarker(remote) and not hasTargetMarker(path))
        if reset_only then
            print(table.concat({ "reset_sync", suffix, attempt, path == device_a and "a" or "b",
                schedule, downloads, uploads }, "\t"))
            reset_preserved = reset_preserved and schedule == table.concat(expected, "\t")
        else
            expectSchedule(path, expected)
            assert(hasTargetMarker(path .. ".sync"))
        end
    end

    if first == "unchanged device" then syncSchedule(device_b, before_reset) end
    syncSchedule(device_a, after_reset)
    syncSchedule(device_b, after_reset)
    syncSchedule(device_a, after_reset)
    if reset_only then
        print(table.concat({ "reset_complete", suffix, tostring(reset_preserved) }, "\t"))
        all_resets_preserved = all_resets_preserved and reset_preserved
    else
        expectSchedule(device_b, after_reset)
    end
end

return setSchedule, all_resets_preserved, before_reset, after_reset
