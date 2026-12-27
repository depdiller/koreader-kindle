-- Inspect only a disposable copy. SQLite must read the committed WAL too.
local ffi = require("ffi")
ffi.cdef[[
typedef struct sqlite3 sqlite3;
typedef struct sqlite3_stmt sqlite3_stmt;
int sqlite3_open_v2(const char *, sqlite3 **, int flags, const char *);
int sqlite3_prepare_v2(sqlite3 *, const char *, int, sqlite3_stmt **, const char **);
int sqlite3_step(sqlite3_stmt *);
const unsigned char *sqlite3_column_text(sqlite3_stmt *, int);
int sqlite3_finalize(sqlite3_stmt *);
int sqlite3_close(sqlite3 *);
]]
local sql = ffi.load(arg[1])
local handle = ffi.new("sqlite3 *[1]")
assert(sql.sqlite3_open_v2(arg[2], handle, 1, nil) == 0, "cannot open snapshot read-only")

local function scalar(query)
    local result = ffi.new("sqlite3_stmt *[1]")
    assert(sql.sqlite3_prepare_v2(handle[0], query, -1, result, nil) == 0, "incompatible schema")
    local statement = result[0]
    assert(sql.sqlite3_step(statement) == 100, "missing SQLite result")
    local value = sql.sqlite3_column_text(statement, 0)
    assert(value ~= nil, "unexpected NULL")
    local text = ffi.string(value)
    assert(sql.sqlite3_step(statement) == 101, "ambiguous SQLite result")
    assert(sql.sqlite3_finalize(statement) == 0)
    return text
end

local function table_exists(name)
    local kind = scalar("SELECT COALESCE((SELECT type FROM sqlite_master WHERE name='" .. name
        .. "'), 'none')")
    assert(kind == "none" or kind == "table", "invalid schema object")
    return kind == "table"
end

local function column_exists(name, column)
    return scalar("SELECT count(*) FROM pragma_table_info('" .. name
        .. "') WHERE name='" .. column .. "'") == "1"
end

local function check_markers()
    if table_exists("kindlehf_sync_target") then
        local target = scalar("SELECT target FROM kindlehf_sync_target")
        assert(#target == 64 and target:match("^[0-9a-f]+$"), "invalid sync target")
    end
    if table_exists("kindlehf_sync_v2_guard") then
        assert(column_exists("kindlehf_sync_v2_guard", "version"))
        if column_exists("kindlehf_sync_v2_guard", "lineage") then
            local lineage = scalar("SELECT CASE WHEN version=1 THEN lineage END FROM kindlehf_sync_v2_guard")
            assert(#lineage == 32 and lineage:match("^[0-9a-f]+$"), "invalid sync lineage")
        else
            assert(scalar("SELECT count(*) FROM kindlehf_sync_v2_guard") == "0")
        end
    end
end

local function check_cards()
    assert(table_exists("title"))
    for _, name in ipairs({ "vocabulary", "title" }) do
        assert(scalar("SELECT group_concat(name) FROM pragma_table_info('" .. name
            .. "') WHERE pk>0") == "id", "invalid primary key")
    end
    assert(scalar([[SELECT EXISTS (SELECT 1 FROM pragma_index_list('title') i
        WHERE i."unique"=1 AND i.partial=0
        AND (SELECT group_concat(name) FROM pragma_index_info(i.name))='name')]]) == "1")
    assert(scalar([[SELECT NOT EXISTS (SELECT id, word, title_id, create_time, review_time,
        due_time, review_count, prev_context, next_context, streak_count, highlight, note,
        source, definition_kind, definition_word FROM vocabulary LIMIT 0)]]) == "1")
    assert(scalar([[SELECT NOT EXISTS (SELECT 1 FROM vocabulary v LEFT JOIN title t ON t.id=v.title_id
        WHERE (v.title_id IS NOT NULL AND (t.name IS NULL OR t.filter IS NULL))
           OR v.id IS NULL OR v.id='' OR v.word IS NULL OR v.create_time IS NULL OR v.due_time IS NULL
           OR v.review_count IS NULL OR v.streak_count IS NULL)]]) == "1", "invalid card or book link")
end

assert(scalar("PRAGMA quick_check") == "ok" and table_exists("vocabulary"))
local version = tonumber(scalar("PRAGMA user_version"))
-- A pre-card, unbound cache is saved verbatim, but never used as the live DB.
if arg[2]:match("%.sync$") and version >= 0 and version < 20261214
        and not table_exists("kindlehf_sync_target") and not table_exists("kindlehf_sync_v2_guard")
        and not column_exists("vocabulary", "id") then
    for _, name in ipairs({ "word", "create_time", "due_time" }) do
        assert(column_exists("vocabulary", name))
    end
else
    assert(version == 20261214, "unsupported Vocabulary version")
    check_cards()
    check_markers()
end
assert(sql.sqlite3_close(handle[0]) == 0)
