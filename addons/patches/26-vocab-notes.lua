local DataStorage = require("datastorage")
local Event = require("ui/event")
local Utf8Proc = require("ffi/utf8proc")
local ReaderUI = require("apps/reader/readerui")
local SQ3 = require("lua-ljsqlite3/init")
local JSON = require("json")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local userpatch = require("userpatch")
local util = require("util")

local db_location = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"

local function withDatabase(mode, action)
    local opened, conn = pcall(SQ3.open, db_location, mode)
    if not opened then return nil, conn end
    local ok, result, detail = pcall(action, conn)
    if not ok and mode == "rw" then pcall(conn.exec, conn, "ROLLBACK") end
    local closed, close_err = pcall(conn.close, conn)
    if not closed then logger.warn("Vocab notes: failed to close database", close_err) end
    if not ok then return nil, result end
    return result, detail
end

local function ensureColumns(conn)
    local columns = conn:exec("PRAGMA table_info(vocabulary)")
    local present = {}
    for _, name in ipairs(columns and columns.name or {}) do
        present[name] = true
    end
    if not present.note then conn:exec("ALTER TABLE vocabulary ADD COLUMN note TEXT") end
    if not present.source then conn:exec("ALTER TABLE vocabulary ADD COLUMN source TEXT") end
end

local function runStatement(conn, sql, ...)
    local stmt = conn:prepare(sql)
    stmt:bind(...)
    local row = stmt:step()
    stmt:close()
    return row
end

local function foldWord(word)
    if word:find("%z") then return end
    if not word:find("[\128-\255]") then return word:lower() end
    if util.fixUtf8(word, "") == word then return Utf8Proc.lowercase(word) end
end

local function findWord(conn, word)
    if type(word) ~= "string" or word == "" then return end
    if runStatement(conn, "SELECT 1 FROM vocabulary WHERE word = ?", word) then return word end

    -- Keep existing spellings and prefer an exact row when old databases contain case variants.
    local folded = foldWord(word)
    if not folded then return end
    local stmt = conn:prepare("SELECT word FROM vocabulary ORDER BY word")
    local found
    for row in stmt:rows() do
        if foldWord(row[1]) == folded then
            found = row[1]
            break
        end
    end
    stmt:close()
    return found
end

local function readCard(conn, word)
    word = findWord(conn, word)
    if not word then return false end
    local row = runStatement(conn, [[
        SELECT vocabulary.note, vocabulary.source, title.name,
            vocabulary.prev_context, vocabulary.next_context, vocabulary.highlight, vocabulary.due_time
        FROM vocabulary LEFT JOIN title ON title_id = title.id WHERE word = ?
    ]], word)
    if not row then return false end
    return {
        word = word, note = row[1], source = row[2], book_title = row[3],
        prev_context = row[4], next_context = row[5], highlight = row[6], due_time = tonumber(row[7]),
    }
end

local function nonblank(value)
    return type(value) == "string" and value:gsub("\194\160", ""):find("%S") ~= nil
end

local function readSource(encoded)
    if not nonblank(encoded) then return end
    local ok, source = pcall(JSON.decode, encoded)
    if not ok or type(source) ~= "table" then return end
    local position = source[3]
    local has_position = nonblank(position)
        or (type(position) == "number" and position >= 1 and position % 1 == 0)
    if nonblank(source[1]) and nonblank(source[2]) and has_position and nonblank(source[4])
            and type(source[5]) == "string" and type(source[6]) == "string" then
        return source
    end
end

local function isComplete(card)
    return card and nonblank(card.note) and readSource(card.source) ~= nil
end

local function getCard(word)
    return withDatabase("ro", function(conn)
        local card = readCard(conn, word)
        return isComplete(card) and card or false
    end)
end

local function hasWord(word)
    local card, err = getCard(word)
    if card == nil then return nil, err end
    return card ~= false
end

local source_validator_registered = false
local function completeCardCondition(conn)
    -- KindleHF SQLite is built without JSON functions.
    conn:setscalar("vocab_has_source", function(source) return readSource(source) and 1 or 0 end)
    if not source_validator_registered then
        -- setscalar disables JIT on sqlite3_step's wrapper. Discard older traces that inlined it.
        jit.flush()
        source_validator_registered = true
    end
    return "length(trim(vocabulary.note, char(9,10,11,12,13,32,160))) > 0 AND vocab_has_source(vocabulary.source) = 1"
end

local function getBookId(conn, entry)
    local identity = entry.book_identity or readSource(entry.source)
    if identity then
        -- A renamed group is reusable only when its saved passages establish a single match.
        local matching, mismatched = {}, {}
        local stmt = conn:prepare([[
            SELECT id, source FROM vocabulary JOIN title ON title_id = id
            WHERE source IS NOT NULL AND id IN (
                SELECT title_id FROM vocabulary WHERE instr(source, ?) > 0
            )
        ]])
        stmt:bind(identity[2])
        for row in stmt:rows() do
            local id, source = tonumber(row[1]), readSource(row[2])
            if source and source[1] == identity[1] and source[2] == identity[2] then
                matching[id] = true
            else
                mismatched[id] = true
            end
        end
        stmt:close()
        local id = next(matching)
        if id and not next(matching, id) and not mismatched[id] then return id end
    end
    local title = entry.book_title or ""
    runStatement(conn, "INSERT OR IGNORE INTO title (name) VALUES (?)", title)
    return assert(runStatement(conn, "SELECT id FROM title WHERE name = ?", title))[1]
end

local function saveDefinition(entry, expected, word_only)
    if not nonblank(entry.word) or not nonblank(entry.note) then return nil, "missing_definition" end
    return withDatabase("rw", function(conn)
        conn:exec("BEGIN IMMEDIATE")
        local current = readCard(conn, entry.word)
        if expected and (not current or current.word ~= expected.word) then
            conn:exec("ROLLBACK")
            return nil, "Vocabulary card was removed"
        end
        local current_complete = isComplete(current)
        local source = entry.source or (current and current.source)
        if not readSource(source) or (not current_complete and not entry.source) then
            conn:exec("ROLLBACK")
            return nil, "missing_source"
        end
        local outcome = "saved"
        if current then
            if (word_only and current_complete) or (current.note == entry.note and current.source == source) then
                outcome = "unchanged"
            elseif (expected and (current.note ~= expected.note or current.source ~= expected.source
                    or current.book_title ~= expected.book_title or current.prev_context ~= expected.prev_context
                    or current.next_context ~= expected.next_context or current.highlight ~= expected.highlight))
                    or (not expected and current_complete) then
                conn:exec("ROLLBACK")
                return false, current
            elseif entry.source then
                local book_id = getBookId(conn, entry)
                runStatement(conn, [[
                    UPDATE vocabulary SET note = ?, source = ?, title_id = ?,
                        prev_context = ?, next_context = ?, highlight = ? WHERE word = ?
                ]], entry.note, source, book_id, entry.prev_context, entry.next_context, entry.highlight, current.word)
            else
                runStatement(conn, "UPDATE vocabulary SET note = ? WHERE word = ?", entry.note, current.word)
            end
        else
            local book_id = getBookId(conn, entry)
            local timestamp = entry.time or os.time()
            runStatement(conn, [[
                INSERT INTO vocabulary (word, title_id, create_time, due_time, review_time,
                    prev_context, next_context, highlight, note, source)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ]], entry.word, book_id, timestamp, timestamp + 300, timestamp,
                entry.prev_context, entry.next_context, entry.highlight, entry.note, entry.source)
        end
        conn:exec("COMMIT")
        return true, outcome
    end)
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

local function canLocate(reader, position)
    local document = reader and reader.document
    if not document then return false end
    if type(position) == "number" and reader.paging then
        return position >= 1 and position % 1 == 0 and position <= document.info.number_of_pages
    end
    if type(position) == "string" and reader.rolling then
        local ok, valid = pcall(document.isXPointerInDocument, document, position)
        return ok and valid
    end
    return false
end

-- Keep native PDF coordinates independent of the current zoom and rotation.
local function validNativePosition(reader, page, x, y)
    return canLocate(reader, page)
        and type(x) == "number" and math.abs(x) < math.huge
        and type(y) == "number" and math.abs(y) < math.huge
end

local function packNativePosition(reader, pos)
    if type(pos) == "table" and validNativePosition(reader, pos.page, pos.x, pos.y) then
        return { pos.page, pos.x, pos.y }
    end
end

local function unpackNativePosition(reader, pos)
    if type(pos) == "table" and validNativePosition(reader, pos[1], pos[2], pos[3]) then
        return { page = pos[1], x = pos[2], y = pos[3] }
    end
end

local initReader = ReaderUI.init
function ReaderUI:init(...)
    -- The file at this path can change while the engine still holds the old book.
    local path = self.document and self.document.file
    if path and lfs.attributes(path, "mode") == "file" then
        self._vocab_open_fingerprint = util.partialMD5(path)
    end
    return initReader(self, ...)
end

local function capture(word, text, reader, selection)
    local entry = { word = word, note = text, book_title = getBookTitle(reader) }
    local document = reader and reader.document
    if not document then return entry end
    local file = document.file
    local fingerprint = reader._vocab_open_fingerprint
    if not (file and fingerprint and lfs.attributes(file, "mode") == "file" and util.partialMD5(file) == fingerprint) then
        fingerprint = nil
    end
    if fingerprint then entry.book_identity = { file, fingerprint } end
    if not selection then return entry end

    local highlight = reader.highlight
    local settings = G_reader_settings:readSetting("vocabulary_builder", {})
    if highlight and settings.with_context ~= false then
        local active = highlight.selected_text
        local restore_source = active and active.pos0 == selection.pos0 and active.pos1 == selection.pos1
        -- CRE context extraction replaces its selection. Only draw a range the reader still owns.
        local ok, prev, next_text = pcall(document.getSelectedWordContext, document,
            selection.text, 15, selection.pos0, selection.pos1, restore_source)
        if reader.rolling and active and active.pos0 and active.pos1 and (not restore_source or not ok) then
            pcall(document.getTextFromXPointers, document, active.pos0, active.pos1, true)
        end
        if ok then entry.prev_context, entry.next_context = prev, next_text end
    end

    local quote = selection.text
    if quote and quote ~= word then entry.highlight = quote end
    local pos0 = selection.pos0
    local position = type(pos0) == "table" and pos0.page or pos0
    if not fingerprint or not canLocate(reader, position) then return entry end

    local props = reader.doc_props or {}
    -- An array keeps the encoding stable for identical source snapshots.
    local source = {
        file, fingerprint, position, quote or word,
        props.title or props.display_title or entry.book_title or "", props.authors or "",
    }
    local pos1 = selection.pos1
    if reader.rolling and canLocate(reader, pos1) then
        source[7] = { pos0, pos1 }
    elseif reader.paging then
        local first, last = packNativePosition(reader, pos0), packNativePosition(reader, pos1)
        if first and last then source[7] = { first, last } end
    end
    entry.source = JSON.encode(source)
    return entry
end

local function resolveSource(card, reader)
    local source = readSource(card.source)
    local document = reader and reader.document
    if not (source and document and document.file == source[1]
            and reader._vocab_open_fingerprint == source[2]) then return end
    local path = source[1]
    local saved_attributes = lfs.attributes(path)
    if not (saved_attributes and saved_attributes.mode == "file") then return end

    local function sourceMatches()
        local attributes = lfs.attributes(path)
        return attributes and attributes.mode == "file"
            and attributes.dev == saved_attributes.dev and attributes.ino == saved_attributes.ino
            and attributes.size == saved_attributes.size and attributes.modification == saved_attributes.modification
            and attributes.change == saved_attributes.change
    end
    if util.partialMD5(path) == source[2] and canLocate(reader, source[3]) and sourceMatches() then
        local position, range = source[3], source[7]
        if reader.rolling then
            if type(range) == "table" and range[1] == position and canLocate(reader, range[2])
                    and document:compareXPointers(position, range[2]) == 1 then
                return position, sourceMatches, range
            end
            return position, sourceMatches, { position, quote = source[4] }
        elseif type(range) == "table" then
            local first, last = unpackNativePosition(reader, range[1]), unpackNativePosition(reader, range[2])
            if first and last and first.page == position and first.page <= last.page then
                return position, sourceMatches, { first, last }
            end
        end
        return position, sourceMatches
    end
end

package.loaded.vocab_notes = {
    addWord = function(entry) return saveDefinition(entry, nil, true) end,
    saveDefinition = saveDefinition,
    getCard = getCard,
    hasWord = hasWord,
    openCard = function(word, ui, parent)
        if ui then return ui:handleEvent(Event:new("OpenVocabularyCard", word, parent)) end
    end,
    getDefinition = function(word)
        local card = getCard(word)
        return card and card.note or nil
    end,
    getBookTitle = getBookTitle,
    capture = capture,
    decodeSource = function(card) return readSource(card.source) end,
    completeCardCondition = completeCardCondition,
    resolveSource = resolveSource,
}

-- The native plugin creates the database while loading its DB module.
userpatch.registerPatchPluginFunc("vocabbuilder", function()
    local ok, err = withDatabase("rw", function(conn)
        conn:exec("BEGIN IMMEDIATE")
        ensureColumns(conn)
        conn:exec("COMMIT")
        return true
    end)
    if not ok then logger.warn("Vocab notes: failed to migrate database", err) end
end)
