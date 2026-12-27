-- Reuse a renamed group only if its saved passages establish a single match.
local function matchingBook(conn, identity, readSource)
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

return function(Card, Definition, reads, readSource, runStatement, withDatabase, now)
    local function getBookId(conn, entry)
        local identity = entry.book_identity or readSource(entry.source)
        local id = identity and matchingBook(conn, identity, readSource)
        if id then return id end
        local title = entry.book_title or ""
        runStatement(conn, "INSERT OR IGNORE INTO title (name) VALUES (?)", title)
        return assert(runStatement(conn, "SELECT id FROM title WHERE name = ?", title))[1]
    end

    local function write(conn, action, entry, current)
        if action == "edit" then
            runStatement(conn, "UPDATE vocabulary SET note = ? WHERE id = ?", entry.note, current.id)
            return
        end
        local kind, definition_word = Card.definitionOrigin(entry)
        local book_id = getBookId(conn, entry)
        if action == "replace" then
            -- Replacing the content starts a new review schedule on the same card ID.
            local timestamp = now()
            runStatement(conn, [[
                UPDATE vocabulary SET note = ?, source = ?, title_id = ?, prev_context = ?,
                    next_context = ?, highlight = ?, definition_kind = ?, definition_word = ?,
                    review_time = ?, due_time = ?, review_count = 0, streak_count = 0 WHERE id = ?
            ]], entry.note, entry.source, book_id, entry.prev_context, entry.next_context, entry.highlight,
                kind, definition_word, timestamp, timestamp + Card.initial_review_delay, current.id)
        else
            local timestamp = entry.time or now()
            runStatement(conn, [[
                INSERT INTO vocabulary (word, title_id, create_time, due_time, review_time,
                    prev_context, next_context, highlight, note, source, definition_kind, definition_word)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ]], entry.word, book_id, timestamp, timestamp + Card.initial_review_delay, timestamp,
                entry.prev_context, entry.next_context, entry.highlight, entry.note, entry.source, kind, definition_word)
        end
    end

    return function(entry, expected)
        local valid, problem = Definition.validate(Card, entry, expected)
        if not valid then return valid, problem end
        return withDatabase("rw", function(conn)
            conn:exec("BEGIN IMMEDIATE")
            local current = entry.id and reads.readCardById(conn, entry.id)
            local action, err = Definition.plan(Card, entry, expected, current, readSource, reads.isComplete)
            if not action then
                conn:exec("ROLLBACK")
                return action, err
            end
            write(conn, action, entry, current)
            conn:exec("COMMIT")
            return true, "saved"
        end)
    end
end
