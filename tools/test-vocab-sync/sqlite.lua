local SQ3 = require("lua-ljsqlite3/init")

local context = ...
local DB = context.DB
local notes = context.notes
local original = context.original
local withDatabase = context.withDatabase

-- Native SQL can already be hot before Words registers its first Lua scalar.
do
    local conn = SQ3.open(":memory:")
    conn:exec([[
        CREATE TABLE vocabulary (id INTEGER, note TEXT, source TEXT);
        WITH RECURSIVE cards(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM cards WHERE i<300)
        INSERT INTO vocabulary SELECT i, 'Definition', NULL FROM cards;
    ]])
    local set_source = conn:prepare("UPDATE vocabulary SET source = ? WHERE id % 2 = 1")
    set_source:bind(original.source):step()
    set_source:close()
    local function selectCards(condition)
        return conn:exec("SELECT id FROM vocabulary WHERE " .. condition .. " ORDER BY id").id
    end

    jit.opt.start("hotloop=1", "hotexit=1")
    for _ = 1, 200 do assert(#selectCards("id > 0") == 300) end
    local condition = notes.completeCardCondition(conn)
    local cards = selectCards(condition)
    assert(#cards == 150 and cards[1] == 1 and cards[150] == 299,
        "Vocabulary must filter complete cards after SQLite's query loop has been compiled")
    conn:close()
end

-- Last operation, since the current client must now refuse the active database.
withDatabase(DB.path, function(conn) conn:exec("PRAGMA user_version=20261215") end)
assert(not pcall(DB.createDB, DB), "Opened a newer vocabulary for migration")
withDatabase(DB.path, function(conn)
    assert(tonumber(conn:rowexec("PRAGMA user_version")) == 20261215, "Local schema downgraded")
end)

print("Vocabulary saves and sync verified on local SQLite, WAL, and scripted WebDAV and Dropbox fixtures")
