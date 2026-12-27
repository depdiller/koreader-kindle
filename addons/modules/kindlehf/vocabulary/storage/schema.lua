local DB_SCHEMA_VERSION = 20261214
local VOCABULARY_TABLE = [[
    CREATE TABLE IF NOT EXISTS %s (
        id              TEXT PRIMARY KEY NOT NULL DEFAULT (lower(hex(randomblob(16)))),
        word            TEXT NOT NULL,
        title_id        INTEGER,
        create_time     INTEGER NOT NULL,
        review_time     INTEGER,
        due_time        INTEGER NOT NULL,
        review_count    INTEGER NOT NULL DEFAULT 0,
        prev_context    TEXT,
        next_context    TEXT,
        streak_count    INTEGER NOT NULL DEFAULT 0,
        highlight       TEXT,
        note            TEXT,
        source          TEXT,
        definition_kind TEXT,
        definition_word TEXT
    );
]]
local TITLE_TABLE = [[
    CREATE TABLE IF NOT EXISTS title (
        id     INTEGER PRIMARY KEY,
        name   TEXT UNIQUE,
        filter INTEGER NOT NULL DEFAULT 1
    );
]]
local VOCABULARY_INDEXES = [[
    CREATE INDEX IF NOT EXISTS vocabulary_word_index ON vocabulary(word);
    CREATE INDEX IF NOT EXISTS due_time_index ON vocabulary(due_time);
    CREATE INDEX IF NOT EXISTS title_id_index ON vocabulary(title_id);
    CREATE INDEX IF NOT EXISTS title_name_index ON title(name);
]]
local vocabulary_fields = {
    "id", "word", "title_id", "create_time", "review_time", "due_time", "review_count",
    "prev_context", "next_context", "streak_count", "highlight",
    "note", "source", "definition_kind", "definition_word",
}
local vocabulary_field_list = table.concat(vocabulary_fields, ", ")

local function tableColumns(conn, schema, name)
    local columns = conn:exec("PRAGMA " .. schema .. ".table_info(" .. name .. ")")
    local present = {}
    for _, column in ipairs(columns and columns.name or {}) do
        present[column] = true
    end
    return present
end

local function vocabularyColumns(conn, schema)
    return tableColumns(conn, schema, "vocabulary")
end

-- Absence of the marker table is a supported legacy layout. Once the table
-- exists, exactly one readable target is required (rowexec rejects duplicates).
local function cacheTarget(conn)
    local marker = conn:rowexec([[
        SELECT COALESCE((SELECT type FROM sqlite_master WHERE name = 'kindlehf_sync_target'), 'unbound')
    ]])
    if marker == "unbound" then
        local columns = vocabularyColumns(conn, "main")
        assert(columns.word and columns.create_time and columns.due_time, "Invalid legacy vocabulary cache")
        return nil
    end
    assert(marker == "table", "Invalid vocabulary cache marker")
    local target = conn:rowexec("SELECT target FROM kindlehf_sync_target")
    assert(type(target) == "string" and target:match("^[0-9a-f]+$"), "Invalid vocabulary cache target")
    return target
end

local function vocabularyProjection(columns, title_id)
    -- Older versions reused word as their key and create_time as the incarnation.
    -- Hex encoding preserves exact spellings, including punctuation and mixed case.
    local legacy_fields = {
        id = "'legacy:' || create_time || ':' || hex(CAST(word AS BLOB))",
        title_id = title_id,
        review_count = "0",
        streak_count = columns.review_count and "COALESCE(review_count, 0)" or "0",
    }
    local fields = {}
    for i, field in ipairs(vocabulary_fields) do
        if field == "title_id" and title_id then
            fields[i] = title_id
        elseif columns[field] then
            fields[i] = field
            if field == "streak_count" or field == "review_count" then
                fields[i] = "COALESCE(" .. field .. ", 0)"
            end
        else
            fields[i] = legacy_fields[field] or "NULL"
        end
    end
    return table.concat(fields, ", ")
end

local function requireSupportedSchema(conn, schema)
    local version = tonumber(conn:rowexec("PRAGMA " .. schema .. ".user_version"))
    assert(version and version <= DB_SCHEMA_VERSION, "Vocabulary requires a newer version of KOReader")
    return version
end

-- Legacy snapshots may omit whole features. Once a database uses card IDs,
-- filling in missing columns or a dangling book link would hide edits.
local function validateSync(conn, schema, guard, columns)
    columns = columns or vocabularyColumns(conn, schema)
    local marker = tableColumns(conn, schema, guard)
    if not (columns.id or columns.definition_kind or columns.definition_word or next(marker))
            and requireSupportedSchema(conn, schema) ~= DB_SCHEMA_VERSION then return end
    assert(not next(marker) or marker.version, "Invalid vocabulary sync guard")
    for _, field in ipairs(vocabulary_fields) do
        assert(columns[field], "Missing vocabulary column: " .. field)
    end
    local titles = tableColumns(conn, schema, "title")
    assert(titles.id and titles.name and titles.filter, "Invalid vocabulary title table")
    local invalid = conn:rowexec(([[
        SELECT 1 FROM %s.vocabulary AS card LEFT JOIN %s.title AS book ON book.id = card.title_id
        WHERE (card.title_id IS NOT NULL AND (book.name IS NULL OR book.filter IS NULL))
            OR card.id IS NULL OR card.id = '' OR card.word IS NULL
            OR card.create_time IS NULL OR card.due_time IS NULL
            OR card.review_count IS NULL OR card.streak_count IS NULL
        LIMIT 1
    ]]):format(schema, schema))
    assert(not invalid, "Invalid vocabulary row or book reference")
    return marker
end

local function migrateVocabulary(conn)
    requireSupportedSchema(conn, "main")
    conn:exec(TITLE_TABLE)
    local title_columns = tableColumns(conn, "main", "title")
    if not title_columns.filter then
        conn:exec("ALTER TABLE title ADD filter INTEGER NOT NULL DEFAULT 1")
    end

    local columns = vocabularyColumns(conn, "main")
    if not columns.word then
        conn:exec(VOCABULARY_TABLE:format("vocabulary"))
    elseif not columns.id then
        local title_id
        if columns.book_title then
            conn:exec("INSERT OR IGNORE INTO title (name) SELECT DISTINCT book_title FROM vocabulary WHERE book_title IS NOT NULL")
            title_id = "(SELECT id FROM title WHERE name = vocabulary.book_title)"
            if columns.title_id then title_id = "COALESCE(title_id, " .. title_id .. ")" end
        end
        conn:exec(VOCABULARY_TABLE:format("vocabulary_by_id"))
        conn:exec("INSERT INTO vocabulary_by_id (" .. vocabulary_field_list .. ") SELECT "
            .. vocabularyProjection(columns, title_id) .. " FROM vocabulary")
        conn:exec("DROP TABLE vocabulary; ALTER TABLE vocabulary_by_id RENAME TO vocabulary")
    end
    conn:exec(VOCABULARY_INDEXES .. "PRAGMA user_version=" .. DB_SCHEMA_VERSION)
end

local function attachVocabulary(conn, path, schema)
    local stmt = conn:prepare("ATTACH DATABASE ? AS " .. schema)
    stmt:bind(path)
    stmt:step()
    stmt:close()
    requireSupportedSchema(conn, schema)
    return tonumber(conn:rowexec("PRAGMA " .. schema .. ".schema_version")) ~= 0
end

-- Only names cross database boundaries. Older files may have inline titles,
-- or no grouping information at all. Never interpret their IDs in main.title.
local function bookTitle(conn, schema, columns)
    local fallback = columns.book_title and "book_title" or "NULL"
    if not columns.title_id then return fallback end
    local titles = tableColumns(conn, schema, "title")
    if not (titles.id and titles.name) then
        assert(schema == "cached_db" or columns.book_title, "Downloaded vocabulary has no title table")
        return fallback
    end
    return "COALESCE((SELECT name FROM " .. schema .. ".title WHERE id = "
        .. schema .. ".vocabulary.title_id), " .. fallback .. ")"
end

local function stageVocabulary(conn, name, schema, columns)
    local table_name = "temp." .. name
    conn:exec(VOCABULARY_TABLE:format(table_name))
    conn:exec("ALTER TABLE " .. table_name .. " ADD COLUMN book_title TEXT")
    conn:exec("INSERT INTO " .. table_name .. " (" .. vocabulary_field_list .. ", book_title) SELECT "
        .. vocabularyProjection(columns, "NULL") .. ", " .. bookTitle(conn, schema, columns)
        .. " FROM " .. schema .. ".vocabulary")
end

return {
    fields = vocabulary_fields,
    cacheTarget = cacheTarget,
    field_list = vocabulary_field_list,
    tableColumns = tableColumns,
    vocabularyColumns = vocabularyColumns,
    check = requireSupportedSchema,
    validateSync = validateSync,
    migrate = migrateVocabulary,
    attach = attachVocabulary,
    stage = stageVocabulary,
}
