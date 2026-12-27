-- Reconcile only the staging copy. Attach the remote and ancestor for reads.
local JSON = require("json")

-- The Kindle SQLite build lacks JSON support. A different passage still
-- belongs to the same book when both its saved path and fingerprint agree.
local function sameBook(before, after)
    local function identity(source)
        if type(source) ~= "string" then return end
        local ok, fields = pcall(JSON.decode, source)
        if ok and type(fields) == "table" and type(fields[1]) == "string" and fields[1] ~= ""
                and type(fields[2]) == "string" and fields[2] ~= "" then return fields end
    end
    local old, new = identity(before), identity(after)
    return old and new and old[1] == new[1] and old[2] == new[2] and 1 or 0
end

local comparison_registered = false
local function resolveGroups(conn, rules)
    conn:setscalar("vocab_same_book", sameBook)
    if not comparison_registered then
        -- setscalar disables JIT on sqlite3_step. Drop traces that inlined it
        -- before registration, just as for vocab_has_source in card-reads.lua.
        jit.flush()
        comparison_registered = true
    end
    conn:exec(rules.resolveGroups)
end

local function inspectCache(conn, schema, attributes, path, required)
    if not path then return {} end
    local info, err, errno = attributes(path)
    -- Direct imports may supply a path before the first sync. A scoped sync
    -- supplies it only after confirming the marker, so disappearance is fatal.
    if not info and errno == 2 and not required then return {} end
    assert(info, err or "Could not inspect vocabulary cache")
    assert(schema.attach(conn, path, "cached_db"), "Vocabulary cache has no schema")
    local columns = schema.vocabularyColumns(conn, "cached_db")
    assert(columns.word and columns.create_time and columns.due_time, "Invalid vocabulary cache")
    return columns
end

local function inspect(conn, schema, attributes, cached_path, income_path, received)
    local downloaded = attributes(income_path)
    if received ~= nil then
        assert((not not downloaded) == received, "Vocabulary download does not match server response")
    end
    local cached_columns = inspectCache(conn, schema, attributes, cached_path, received ~= nil)
    local incoming_columns
    if downloaded then
        assert(schema.attach(conn, income_path, "income_db"), "Downloaded vocabulary has no schema")
        incoming_columns = schema.vocabularyColumns(conn, "income_db")
        assert(incoming_columns.word and incoming_columns.create_time and incoming_columns.due_time,
            "Downloaded vocabulary has an invalid schema")
    end
    return incoming_columns, cached_columns
end

-- A pre-lineage guard was an empty table. Distinguish it from both an
-- unguarded release snapshot (nil) and an identified lineage (string).
local function readLineage(conn, schema, db, guard, columns)
    local marker = schema.validateSync(conn, db, guard, columns)
    if not (marker and marker.version) then return end
    local name = db .. "." .. guard
    if not marker.lineage then
        assert(tonumber(conn:rowexec("SELECT count(*) FROM " .. name)) == 0, "Invalid vocabulary sync guard")
        return true
    end
    local version, lineage = conn:rowexec("SELECT version, lineage FROM " .. name)
    assert(tonumber(version) == 1 and type(lineage) == "string" and #lineage == 32
        and lineage:match("^[0-9a-f]+$"), "Invalid vocabulary sync lineage")
    return lineage
end

-- Inherit the accepted download even on a new device. Never restore an old
-- lineage from .sync after a writer without conflict checks replaced the file.
local function markSnapshot(conn, guard, lineage)
    local source = type(lineage) == "string" and ("SELECT version, lineage FROM income_db." .. guard)
        or "SELECT 1, lower(hex(randomblob(16)))"
    conn:exec("DROP TABLE IF EXISTS main." .. guard .. "; CREATE TABLE main." .. guard
        .. " (version INTEGER PRIMARY KEY, lineage TEXT NOT NULL); INSERT INTO main." .. guard .. " " .. source)
end

local function reconcile(conn, schema, rules, incoming_columns, cached_columns, interrupted)
    schema.stage(conn, "incoming_vocabulary", "income_db", incoming_columns)
    local cached = cached_columns.word
    if cached then
        schema.stage(conn, "cached_vocabulary", "cached_db", cached_columns)
        -- Older v2 writers can discard a previously published edit or rename.
        if interrupted then
            local unsafe = conn:rowexec(rules.unguardedChange)
            if unsafe then return unsafe, "older-writer" end
        end
        local function deletionConflict(survivor, missing)
            return conn:rowexec(rules.deletionConflict(schema.fields, survivor, missing, cached_columns.id))
        end
        local conflict = deletionConflict("main.vocabulary", "incoming_vocabulary")
            or deletionConflict("incoming_vocabulary", "main.vocabulary")
        if conflict then return conflict, "delete-edit" end
        conflict = conn:rowexec(rules.groupConflict)
        if conflict then return conflict, "group" end
        conn:exec([[
            DELETE FROM main.vocabulary WHERE id IN (SELECT id FROM cached_vocabulary)
                AND id NOT IN (SELECT id FROM incoming_vocabulary)
        ]])
    end

    local query, schedule, base_join = rules.schedules(cached)
    local conflict = conn:rowexec(query)
    if conflict then return conflict, "schedule" end
    local definitions = rules.definitionConflict(incoming_columns, cached_columns)
    if definitions then
        conflict = conn:rowexec(definitions)
        if conflict then return conflict end
    end
    if cached then resolveGroups(conn, rules) end
    conn:exec([[
        INSERT OR IGNORE INTO main.title (name)
            SELECT DISTINCT book_title FROM incoming_vocabulary WHERE book_title IS NOT NULL;
        UPDATE incoming_vocabulary SET title_id = (SELECT id FROM main.title WHERE name = incoming_vocabulary.book_title)
    ]])
    conn:exec(rules.merge(incoming_columns, cached_columns, schedule, base_join, cached))
end

local function compact(conn, cached, logger)
    conn:exec("DROP TABLE temp.incoming_vocabulary; DETACH income_db")
    if cached then conn:exec("DROP TABLE temp.cached_vocabulary; DETACH cached_db") end
    conn:exec("PRAGMA temp_store = 2")
    local vacuum_ok, vacuum_err = pcall(conn.exec, conn, "VACUUM")
    if not vacuum_ok then logger.warn("Failed compacting vocab database:", vacuum_err) end
end

return function(ports, local_path, cached_path, income_path, received)
    local schema, logger = ports.schema, ports.logger
    local conn, conflict, conflict_kind
    local started = false
    local ok, err = pcall(function()
        conn = ports.sqlite.open(local_path, "rw")
        local incoming, cached = inspect(conn, schema, ports.attributes, cached_path, income_path, received)
        if incoming and cached.id and not incoming.id then
            conflict_kind = "legacy"
            error("Downloaded Vocabulary was rewritten in an older format")
        end

        conn:exec("BEGIN IMMEDIATE")
        started = true
        local guard = ports.rules.guard
        readLineage(conn, schema, "main", guard)
        local previous = cached.word and readLineage(conn, schema, "cached_db", guard, cached)
        local lineage = incoming and readLineage(conn, schema, "income_db", guard, incoming)
        schema.migrate(conn)
        if incoming then
            local interrupted = previous and previous ~= lineage
            conflict, conflict_kind = reconcile(conn, schema, ports.rules, incoming, cached, interrupted)
            if conflict then return end
        end
        if received ~= nil then markSnapshot(conn, guard, lineage) end
        conn:exec("COMMIT")
        started = false
        if incoming then compact(conn, cached.word, logger) end
    end)
    if conn then
        if started then pcall(conn.exec, conn, "ROLLBACK") end
        conn:close()
    end
    if not ok then logger.warn("Vocabulary sync failed:", err) end
    if conflict or conflict_kind then return false, conflict, conflict_kind end
    return ok
end
