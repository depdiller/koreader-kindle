local context = ...
local fixture = context.fixture
local readFile = context.readFile
local run = context.run
local transport = context.transport
local warnings = context.warnings
local withDatabase = context.withDatabase
local writeFile = context.writeFile

local function hasTargetMarker(path)
    return withDatabase(path, function(conn)
        return conn:rowexec("SELECT name FROM sqlite_master WHERE name = 'kindlehf_sync_target'") ~= nil
    end)
end

local function seedCache(path, base, target)
    local current, ancestor = readFile(path), readFile(base)
    writeFile(path, ancestor)
    transport(path, { { download_status = 404, upload_status = 201 } }, target)
    assert(run(path, nil, target), warnings[#warnings] or "Could not establish a common ancestor fixture")
    local cache = path .. ".sync"
    -- The archived client stores an unbound ancestor without a target table.
    if not hasTargetMarker(cache) then
        writeFile(path, current)
        return
    end
    local marker = withDatabase(cache, function(conn)
        return conn:rowexec("SELECT target FROM kindlehf_sync_target")
    end)
    -- Use the requested ancestor bytes while retaining the confirmed target identity.
    writeFile(cache, ancestor)
    withDatabase(cache, function(conn)
        conn:exec("CREATE TABLE kindlehf_sync_target (target TEXT PRIMARY KEY NOT NULL)")
        local stmt = conn:prepare("INSERT INTO kindlehf_sync_target VALUES (?)")
        stmt:bind(marker):step()
        stmt:close()
    end)
    writeFile(path, current)
end

local function withCache(name, local_words, base_words)
    local path = fixture(name, local_words)
    seedCache(path, fixture(name .. "-cache", base_words))
    return path
end

return hasTargetMarker, seedCache, withCache
