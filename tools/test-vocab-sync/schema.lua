local context = ...
local DB = context.DB
local expect = context.expect
local fixture = context.fixture
local run = context.run
local transport = context.transport
local withDatabase = context.withDatabase

-- A newer client may depend on fields unknown to this release.
do
    local function future(path)
        withDatabase(path, function(conn)
            conn:exec("ALTER TABLE vocabulary ADD COLUMN extra TEXT DEFAULT 'keep'; PRAGMA user_version=20261215")
        end)
    end
    local function unchanged(path)
        withDatabase(path, function(conn)
            assert(tonumber(conn:rowexec("PRAGMA user_version")) == 20261215, "Future schema downgraded")
            assert(conn:rowexec("SELECT extra FROM vocabulary LIMIT 1") == "keep")
        end)
    end
    for _, fault in ipairs({ "future", "stat" }) do
        local here = fixture("protected-" .. fault, { here = "local" })
        local remote = fixture("download-" .. fault, { there = "remote" })
        if fault == "future" then future(remote) end
        local lfs = require("libs/libkoreader-lfs")
        local attributes = lfs.attributes
        local counts = transport(here, { { remote = remote, upload_status = 204, after_download = function()
            if fault == "stat" then lfs.attributes = function() return nil, "I/O error", 5 end end
        end } })
        local synced = run(here)
        lfs.attributes = attributes
        local gets, puts = counts()
        assert(not synced and gets == 1 and puts == 0, "Unsafe publish after " .. fault)
        expect(here, { here = "local" })
        expect(remote, { there = "remote" })
    end
    for _, side in ipairs({ "local", "remote", "cache" }) do
        local paths = {}
        for _, name in ipairs({ "local", "remote", "cache" }) do
            paths[name] = fixture("future-" .. side .. "-" .. name, { safe = "prior" })
        end
        future(paths[side])
        assert(not DB.onSync(paths["local"], paths.cache, paths.remote), "Merged future " .. side)
        unchanged(paths[side])
        for _, path in pairs(paths) do expect(path, { safe = "prior" }) end
    end
end
