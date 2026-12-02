local DataStorage = require("datastorage")
local SQ3 = require("lua-ljsqlite3/init")
local logger = require("logger")
local userpatch = require("userpatch")

local db_location = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"
local schema_ready = false

local function withTransaction(write)
    local opened, conn = pcall(SQ3.open, db_location, "rw")
    if not opened then return nil, conn end

    local started = false
    local ok, err = pcall(function()
        conn:exec("BEGIN IMMEDIATE")
        started = true
        write(conn)
        conn:exec("COMMIT")
    end)
    if not ok and started then pcall(conn.exec, conn, "ROLLBACK") end
    local closed, close_err = pcall(conn.close, conn)
    if not closed then logger.warn("Vocab notes: failed to close database", close_err) end
    if not ok then return nil, err end
    return true
end

local function ensureNoteColumn(conn)
    local columns = conn:exec("PRAGMA table_info(vocabulary)")
    for _, name in ipairs(columns and columns.name or {}) do
        if name == "note" then return end
    end
    conn:exec("ALTER TABLE vocabulary ADD COLUMN note TEXT")
end

local function runStatement(conn, sql, ...)
    local stmt = conn:prepare(sql)
    stmt:bind(...)
    local row = stmt:step()
    stmt:close()
    return row
end

local function saveDefinition(entry)
    local ok, err = withTransaction(function(conn)
        ensureNoteColumn(conn)
        if runStatement(conn, "SELECT 1 FROM vocabulary WHERE word = ?", entry.word) then
            runStatement(conn, "UPDATE vocabulary SET note = ? WHERE word = ?", entry.note, entry.word)
        else
            local book_title = entry.book_title or ""
            local timestamp = entry.time or os.time()
            runStatement(conn, "INSERT OR IGNORE INTO title (name) VALUES (?)", book_title)
            runStatement(conn, [[
                INSERT INTO vocabulary (word, title_id, create_time, due_time, review_time,
                    prev_context, next_context, highlight, note)
                VALUES (?, (SELECT id FROM title WHERE name = ?), ?, ?, ?, ?, ?, ?, ?)
            ]], entry.word, book_title, timestamp, timestamp + 300, timestamp,
                entry.prev_context, entry.next_context, entry.highlight, entry.note)
        end
    end)
    if ok then schema_ready = true end
    return ok, err
end

local function getDefinition(word)
    local opened, conn = pcall(SQ3.open, db_location, "ro")
    if not opened then return end
    local ok, row = pcall(runStatement, conn, "SELECT note FROM vocabulary WHERE word = ?", word)
    local closed, close_err = pcall(conn.close, conn)
    if not closed then logger.warn("Vocab notes: failed to close database", close_err) end
    if ok and row then return row[1] end
end

local function getBookTitle(ui)
    local props = ui and ui.doc_props
    if props then
        local title, authors = props.title, props.authors
        if title and title ~= "" then
            return authors and authors ~= "" and title .. " - " .. authors or title
        end
        if props.display_title and props.display_title ~= "" then return props.display_title end
    end
    local file = ui and ui.document and ui.document.file
    local name = file and file:match("([^/]+)$")
    if name then return name:match("^(.+)%.[^.]+$") or name end
end

package.loaded["vocab_notes"] = {
    saveDefinition = saveDefinition,
    getDefinition = getDefinition,
    getBookTitle = getBookTitle,
}

-- The native plugin creates the database while loading its DB module.
userpatch.registerPatchPluginFunc("vocabbuilder", function()
    if schema_ready then return end
    local ok, err = withTransaction(ensureNoteColumn)
    if ok then
        schema_ready = true
    else
        logger.warn("Vocab notes: failed to migrate database", err)
    end
end)
