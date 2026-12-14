local DataStorage = require("datastorage")
local Event = require("ui/event")
local Utf8Proc = require("ffi/utf8proc")
local ReaderUI = require("apps/reader/readerui")
local SQ3 = require("lua-ljsqlite3/init")
local JSON = require("json")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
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

local cardQuery = [[
    SELECT vocabulary.id, vocabulary.word, vocabulary.note, vocabulary.source, title.name,
        vocabulary.prev_context, vocabulary.next_context, vocabulary.highlight, vocabulary.due_time,
        vocabulary.definition_kind, vocabulary.definition_word, vocabulary.create_time
    FROM vocabulary LEFT JOIN title ON title_id = title.id
]]

local function cardFromRow(row)
    if not row then return false end
    return {
        id = row[1], word = row[2], note = row[3], source = row[4], book_title = row[5],
        prev_context = row[6], next_context = row[7], highlight = row[8], due_time = tonumber(row[9]),
        definition_kind = row[10], definition_word = row[11], create_time = tonumber(row[12]),
    }
end

local function readCardById(conn, id)
    return cardFromRow(runStatement(conn, cardQuery .. " WHERE vocabulary.id = ?", id))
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

local function readCards(conn, word, cards)
    local stmt = conn:prepare(cardQuery .. " WHERE vocabulary.word = ? ORDER BY create_time DESC, vocabulary.id")
    stmt:bind(word)
    for row in stmt:rows() do
        local card = cardFromRow(row)
        if isComplete(card) then cards[#cards + 1] = card end
    end
    stmt:close()
end

local function getCards(word)
    if not nonblank(word) then return {} end
    return withDatabase("ro", function(conn)
        local cards = {}
        readCards(conn, word, cards)
        if #cards > 0 then return cards end
        local folded = foldWord(word)
        if not folded then return cards end

        -- Scan only the word index. Load full definitions only for matching spellings.
        local match = {}
        local stmt = conn:prepare("SELECT DISTINCT word FROM vocabulary")
        for row in stmt:rows() do
            if row[1] ~= word and foldWord(row[1]) == folded then match[#match + 1] = row[1] end
        end
        stmt:close()
        for _, spelling in ipairs(match) do readCards(conn, spelling, cards) end
        if #match > 1 then
            table.sort(cards, function(a, b)
                local a_time, b_time = a.create_time or -math.huge, b.create_time or -math.huge
                if a_time == b_time then return a.id < b.id end
                return a_time > b_time
            end)
        end
        return cards
    end)
end

local function getCard(word)
    local cards, err = getCards(word)
    if not cards then return nil, err end
    return cards[1] or false
end

local function getCardById(id)
    if not nonblank(id) then return false end
    return withDatabase("ro", function(conn)
        local card = readCardById(conn, id)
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
            SELECT title.id, vocabulary.source FROM vocabulary JOIN title ON title_id = title.id
            WHERE vocabulary.source IS NOT NULL AND title.id IN (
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

local definition_kinds = {
    dictionary = true, ai = true, translate = true, ai_translation = true, koassistant = true,
}

local function definitionOrigin(entry)
    local kind = entry.definition_kind
    if definition_kinds[kind] then
        return kind, nonblank(entry.definition_word) and entry.definition_word or nil
    end
end

local initial_review_delay = 300

local function sameContent(first, second)
    return first.word == second.word and first.note == second.note and first.source == second.source
        and first.book_title == second.book_title and first.prev_context == second.prev_context
        and first.next_context == second.next_context and first.highlight == second.highlight
        and first.definition_kind == second.definition_kind and first.definition_word == second.definition_word
end

local function saveDefinition(entry, expected)
    if not nonblank(entry.word) or not nonblank(entry.note) then return nil, "missing_definition" end
    return withDatabase("rw", function(conn)
        conn:exec("BEGIN IMMEDIATE")
        local kind, definition_word = definitionOrigin(entry)
        if entry.id then
            local current = readCardById(conn, entry.id)
            if not current or current.word ~= entry.word then
                conn:exec("ROLLBACK")
                return nil, "missing_card"
            end
            if expected and (expected.id ~= current.id or not sameContent(current, expected)) then
                conn:exec("ROLLBACK")
                return false, "changed_card"
            end
            if entry.source then
                if not readSource(entry.source) then
                    conn:exec("ROLLBACK")
                    return nil, "missing_source"
                end
                local book_id = getBookId(conn, entry)
                -- Replacing the content starts a new review schedule on the same card ID.
                local timestamp = os.time()
                runStatement(conn, [[
                    UPDATE vocabulary SET note = ?, source = ?, title_id = ?, prev_context = ?,
                        next_context = ?, highlight = ?, definition_kind = ?, definition_word = ?,
                        review_time = ?, due_time = ?, review_count = 0, streak_count = 0 WHERE id = ?
                ]], entry.note, entry.source, book_id, entry.prev_context, entry.next_context, entry.highlight,
                    kind, definition_word, timestamp, timestamp + initial_review_delay, current.id)
            else
                if not isComplete(current) then
                    conn:exec("ROLLBACK")
                    return nil, "missing_source"
                end
                runStatement(conn, "UPDATE vocabulary SET note = ? WHERE id = ?", entry.note, current.id)
            end
        else
            if not readSource(entry.source) then
                conn:exec("ROLLBACK")
                return nil, "missing_source"
            end
            local book_id = getBookId(conn, entry)
            local timestamp = entry.time or os.time()
            runStatement(conn, [[
                INSERT INTO vocabulary (word, title_id, create_time, due_time, review_time,
                    prev_context, next_context, highlight, note, source, definition_kind, definition_word)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ]], entry.word, book_id, timestamp, timestamp + initial_review_delay, timestamp,
                entry.prev_context, entry.next_context, entry.highlight, entry.note, entry.source, kind, definition_word)
        end
        conn:exec("COMMIT")
        return true, "saved"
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
    addWord = saveDefinition,
    saveDefinition = saveDefinition,
    getCard = getCard,
    getCards = getCards,
    getCardById = getCardById,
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
