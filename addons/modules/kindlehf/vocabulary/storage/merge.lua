-- Reconcile only the staging copy. Attach the remote and ancestor for reads.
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

local function reconcile(conn, schema, rules, incoming_columns, cached_columns)
    schema.stage(conn, "incoming_vocabulary", "income_db", incoming_columns)
    local cached = cached_columns.word
    if cached then
        schema.stage(conn, "cached_vocabulary", "cached_db", cached_columns)
        -- Older v2 writers can discard a previously published edit or rename.
        if cached_columns.id and schema.tableColumns(conn, "cached_db", rules.guard).version
                and not schema.tableColumns(conn, "income_db", rules.guard).version then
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
    if cached then conn:exec(rules.resolveGroups) end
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
        schema.validateSync(conn, "main", guard)
        if cached.word then schema.validateSync(conn, "cached_db", guard, cached) end
        if incoming then schema.validateSync(conn, "income_db", guard, incoming) end
        schema.migrate(conn)
        if incoming then
            conflict, conflict_kind = reconcile(conn, schema, ports.rules, incoming, cached)
            if conflict then return end
        end
        if received ~= nil then conn:exec(ports.rules.markSnapshot) end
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
