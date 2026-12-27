local function copyVocabulary(conn, path)
    local stmt = conn:prepare("VACUUM INTO ?")
    stmt:bind(path)
    stmt:step()
    stmt:close()
end

local function applyMergedVocabulary(conn, schema)
    schema.migrate(conn)
    local updates = {}
    for _, column in ipairs(schema.fields) do
        if column ~= "id" then updates[#updates + 1] = column .. " = excluded." .. column end
    end
    conn:exec([[
        UPDATE main.title AS live SET name = merged.name FROM staged.title AS merged
            WHERE live.id = merged.id AND live.name IS NOT merged.name;
        INSERT INTO main.title (id, name, filter)
            SELECT id, name, filter FROM staged.title WHERE id NOT IN (SELECT id FROM main.title);
        DELETE FROM main.vocabulary WHERE id NOT IN (SELECT id FROM staged.vocabulary);
        INSERT INTO main.vocabulary (]] .. schema.field_list .. ") SELECT " .. schema.field_list .. [[
            FROM staged.vocabulary WHERE true ON CONFLICT(id) DO UPDATE SET
    ]] .. table.concat(updates, ", "))
end

local function cacheTarget(stage)
    local info, err, errno = stage.lfs.attributes(stage.cache)
    if not info and errno == 2 then return end -- ENOENT on the first sync.
    assert(info, err or "Could not inspect vocabulary cache")
    local conn = stage.sqlite.open(stage.cache, "ro")
    local ok, target = pcall(stage.schema.cacheTarget, conn)
    conn:close()
    if not ok then error(target) end
    assert(not target or #target == #stage.target, "Invalid vocabulary cache target length")
    return target
end

local function identifyCache(SQ3, path, target)
    assert(target:match("^[0-9a-f]+$"), "Invalid vocabulary sync target")
    local conn = SQ3.open(path, "rw")
    local ok, err = pcall(conn.exec, conn, [[
        CREATE TABLE IF NOT EXISTS kindlehf_sync_target (target TEXT PRIMARY KEY NOT NULL);
        DELETE FROM kindlehf_sync_target;
        INSERT INTO kindlehf_sync_target VALUES (']] .. target .. "');")
    conn:close()
    if not ok then error(err) end
end

local function removeStage(stage)
    local lfs, directory = stage.lfs, stage.directory
    -- A merge can write both the snapshot and the downloaded database.
    local journal_prefix = stage.basename .. "-mj"
    for name in lfs.dir(directory) do
        if name:sub(1, #journal_prefix) == journal_prefix then
            local path = directory .. "/" .. name
            if lfs.symlinkattributes(path, "mode") == "file" then stage.fs.remove(path) end
        end
    end
    for _, path in ipairs({ stage.original, stage.upload, stage.income }) do
        for _, suffix in ipairs({ "", "-journal", "-wal", "-shm" }) do
            stage.fs.remove(path .. suffix)
        end
    end
    return lfs.rmdir(directory)
end

local function acquire(stage, local_path)
    local SQ3, lfs = stage.sqlite, stage.lfs
    -- Keep the lock inode stable across syncs. SQLite releases the lock on process exit.
    stage.lock = SQ3.open(local_path .. ".sync-lock")
    stage.lock:exec("BEGIN IMMEDIATE")
    local mode = lfs.symlinkattributes(stage.directory, "mode")
    if mode then
        assert(mode == "directory" and removeStage(stage), "Could not clean stale vocabulary sync directory")
    end
    assert(lfs.mkdir(stage.directory))
    stage.owns_stage = true

    stage.live = SQ3.open(local_path, "rw")
    stage.schema.check(stage.live, "main")
    stage.version = stage.live:rowexec("PRAGMA main.data_version")
    copyVocabulary(stage.live, stage.original) -- Includes committed changes still in the WAL.
    stage.snapshot = SQ3.open(stage.original, "ro")
end

local function publish(stage, upload, path, etag)
    local live = stage.live
    assert(stage.schema.attach(live, path, "staged"))
    live:exec("BEGIN IMMEDIATE")
    stage.started = true
    assert(live:rowexec("PRAGMA main.data_version") == stage.version, "Vocabulary changed while syncing")
    applyMergedVocabulary(live, stage.schema)

    -- Exclude local writers for this upload only. Both files keep their previous
    -- state if the server rejects the request or the transport raises.
    local status = upload(path, etag)
    local success = type(status) == "number" and status >= 200 and status < 300
    live:exec(success and "COMMIT" or "ROLLBACK")
    stage.started = false
    live:exec("DETACH staged")
    if success then
        -- Bind the confirmed SQLite snapshot after upload. The marker stays
        -- local, and the snapshot and its identity are published together.
        identifyCache(stage.sqlite, path, stage.target)
        assert(stage.fs.rename(path, stage.cache))
    end
    return status
end

local function run(stage, local_path, sync_files, merge, legacy_target)
    acquire(stage, local_path)
    local function mergeAttempt(path, cache, income, received)
        stage.fs.remove(path)
        copyVocabulary(stage.snapshot, path)
        return merge(path, cache, income, received)
    end
    local function publishAttempt(upload, path, etag)
        return publish(stage, upload, path, etag)
    end

    -- Older installations and other cloud targets may leave an unbound .sync.
    -- Keep its bytes until a sync is confirmed, but do not use it as an ancestor.
    local identity = cacheTarget(stage)
    local base = identity == stage.target and stage.cache or nil
    local legacy = legacy_target and identity == legacy_target and stage.cache or nil
    return sync_files(stage.upload, base, stage.income, mergeAttempt, publishAttempt, legacy)
end

local function newStage(ports, local_path, target)
    local directory = local_path .. ".sync-stage"
    local name = ports.basename(local_path)
    return {
        sqlite = ports.sqlite,
        schema = ports.schema,
        lfs = ports.lfs,
        fs = ports.fs,
        target = target,
        cache = local_path .. ".sync",
        directory = directory,
        basename = name,
        original = directory .. "/original",
        income = directory .. "/download",
        upload = directory .. "/" .. name,
    }
end

return function(ports, local_path, sync_files, merge, target, legacy_target)
    assert(target, "Expected vocabulary sync target")
    local stage = newStage(ports, local_path, target)
    local ok, result = pcall(run, stage, local_path, sync_files, merge, legacy_target)
    local snapshot, live, lock = stage.snapshot, stage.live, stage.lock
    local function cleanup(fn, ...)
        local done, problem = pcall(fn, ...)
        if not done then
            if ok then ok, result = false, problem
            else ports.logger.warn("Vocabulary cleanup failed:", problem) end
        end
    end
    if snapshot then cleanup(snapshot.close, snapshot) end
    if live then
        if stage.started then cleanup(live.exec, live, "ROLLBACK") end
        cleanup(live.close, live)
    end
    if stage.owns_stage then
        local cleaned, removed = pcall(removeStage, stage)
        if not cleaned or not removed then ports.logger.warn("Could not remove vocabulary sync directory") end
    end
    if lock then cleanup(lock.close, lock) end
    if not ok then error(result) end
    return result
end
