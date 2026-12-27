-- Reconcile only the staging copy. Attach the remote and ancestor for reads.
local function inspect(conn, schema, attributes, cached_path, income_path, received)
    local downloaded = attributes(income_path)
    if received ~= nil then
        assert((not not downloaded) == received, "Vocabulary download does not match server response")
    end
    local cached = cached_path and attributes(cached_path) and schema.attach(conn, cached_path, "cached_db")
    local cached_columns = cached and schema.vocabularyColumns(conn, "cached_db") or {}
    local incoming_columns
    if downloaded then
        assert(schema.attach(conn, income_path, "income_db"), "Downloaded vocabulary has no schema")
        incoming_columns = schema.vocabularyColumns(conn, "income_db")
        assert(incoming_columns.word and incoming_columns.create_time and incoming_columns.due_time,
            "Downloaded vocabulary has an invalid schema")
    end
    return incoming_columns, cached_columns
end

local function importTitles(conn, schema, incoming_columns)
    local incoming_title
    if incoming_columns.title_id then
        assert(schema.tableColumns(conn, "income_db", "title").name, "Downloaded vocabulary has no title table")
        conn:exec("INSERT OR IGNORE INTO main.title (name) SELECT name FROM income_db.title WHERE name IS NOT NULL")
        -- Map incoming book groups by name without writing the downloaded file.
        incoming_title = "(SELECT main.title.id FROM main.title JOIN income_db.title AS remote_title"
            .. " ON main.title.name = remote_title.name WHERE remote_title.id = income_db.vocabulary.title_id)"
    elseif incoming_columns.book_title then
        conn:exec("INSERT OR IGNORE INTO main.title (name) SELECT DISTINCT book_title FROM income_db.vocabulary WHERE book_title IS NOT NULL")
        incoming_title = "(SELECT id FROM main.title WHERE name = income_db.vocabulary.book_title)"
    end
    return incoming_title
end

local function reconcile(conn, schema, rules, incoming_columns, cached_columns)
    local title = importTitles(conn, schema, incoming_columns)
    schema.stage(conn, "incoming_vocabulary", "income_db", incoming_columns, title)
    local cached = cached_columns.word
    if cached then
        schema.stage(conn, "cached_vocabulary", "cached_db", cached_columns)
        local conflict = conn:rowexec(rules.deletionConflict(schema.fields, "main.vocabulary", "incoming_vocabulary"))
            or conn:rowexec(rules.deletionConflict(schema.fields, "incoming_vocabulary", "main.vocabulary"))
        if conflict then return conflict, "delete-edit" end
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
        schema.migrate(conn)
        if incoming then
            conflict, conflict_kind = reconcile(conn, schema, ports.rules, incoming, cached)
            if conflict then return end
        end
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
