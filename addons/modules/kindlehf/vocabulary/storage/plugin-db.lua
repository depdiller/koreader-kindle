-- Storage adapter for the plugin's own batch, manual-entry and book operations.
-- The KindleHF card review API uses optimistic updates in vocabulary/writes.lua.
return function(SQ3, db_location, notesForReader)
    local DB = {}

    local function writeVocabulary(write)
        local conn = SQ3.open(db_location, "rw")
        local ok, err = pcall(function()
            conn:exec("BEGIN IMMEDIATE")
            write(conn)
            conn:exec("COMMIT")
        end)
        if not ok then pcall(conn.exec, conn, "ROLLBACK") end
        conn:close()
        if not ok then error(err) end
    end

    function DB:batchUpdateItems(items)
        local reviewed = {}
        for _, item in ipairs(items) do
            if item.review_time then
                assert(item.id, "Missing Vocabulary card ID")
                reviewed[#reviewed + 1] = item
            end
        end
        writeVocabulary(function(conn)
            local stmt = conn:prepare([[
                UPDATE vocabulary SET review_count = ?, streak_count = ?, review_time = ?, due_time = ?
                WHERE id = ?
            ]])
            for _, item in ipairs(reviewed) do
                stmt:bind(item.review_count, item.streak_count, item.review_time, item.due_time, item.id):step()
                stmt:clearbind():reset()
            end
            stmt:close()
            conn:exec("DELETE FROM title WHERE NOT EXISTS (SELECT 1 FROM vocabulary WHERE title_id = title.id)")
        end)
        for _, item in ipairs(reviewed) do item.review_time = nil end
    end

    function DB:insertOrUpdate(entry)
        writeVocabulary(function(conn)
            local stmt = conn:prepare("INSERT OR IGNORE INTO title (name) VALUES (?);")
            stmt:bind(entry.book_title)
            stmt:step()
            stmt:close()

            stmt = conn:prepare([[
                INSERT INTO vocabulary (id, word, title_id, create_time, due_time, review_time, prev_context, next_context, highlight)
                VALUES (COALESCE(?, lower(hex(randomblob(16)))), ?, (SELECT id FROM title WHERE name = ?), ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET title_id = excluded.title_id,
                    review_count = MAX(review_count - 1, 0),
                    streak_count = 0,
                    due_time = excluded.due_time,
                    prev_context = COALESCE(excluded.prev_context, prev_context),
                    next_context = COALESCE(excluded.next_context, next_context),
                    highlight = COALESCE(excluded.highlight, highlight);
            ]])
            stmt:bind(entry.id, entry.word, entry.book_title, entry.time, entry.time + 300, entry.time,
                entry.prev_context, entry.next_context, entry.highlight)
            stmt:step()
            stmt:close()
            if tonumber(conn:rowexec("SELECT changes()")) ~= 1 then
                error("Vocabulary entry was not written")
            end
        end)
    end

    function DB:hasWord(word)
        local conn = SQ3.open(db_location, "ro")
        local sql = [[SELECT title.name as book_title, create_time, due_time, prev_context, next_context, highlight
              FROM vocabulary INNER JOIN title ON title_id = title.id WHERE word = ? ORDER BY create_time DESC, vocabulary.id LIMIT 1]]
        local ok, result = pcall(function()
            local stmt = conn:prepare(sql)
            return stmt:bind(word):step()
        end)
        conn:close()
        if not ok then error(result) end
        if result then
            return {
                book_title = result[1],
                create_time = tonumber(result[2]),
                due_time = tonumber(result[3]),
                prev_context = result[4],
                next_context = result[5],
                highlight = result[6],
            }
        else
            return nil
        end
    end

    function DB:updateBookFilters(filters)
        writeVocabulary(function(conn)
            local stmt = conn:prepare("UPDATE title SET filter = ? WHERE id = ?")
            for id, filter in pairs(filters) do
                stmt:bind(filter and 1 or 0, id):step()
                stmt:clearbind():reset()
            end
            stmt:close()
        end)
    end

    function DB:updateBookIdOfCard(card_id, title_id)
        assert(card_id and type(title_id) == "number", "Missing Vocabulary card or title ID")
        writeVocabulary(function(conn)
            local stmt = conn:prepare("UPDATE vocabulary SET title_id = ? WHERE id = ?")
            stmt:bind(title_id, card_id):step()
            stmt:close()
        end)
    end

    function DB:changeBookTitle(id, title)
        writeVocabulary(function(conn)
            local stmt = conn:prepare("UPDATE title SET name = ? WHERE id = ?")
            stmt:bind(title, id):step()
            stmt:close()
            if tonumber(conn:rowexec("SELECT changes()")) ~= 1 then
                error("Vocabulary book was not renamed")
            end
        end)
    end

    function DB:selectBooks()
        local conn = SQ3.open(db_location, "ro")
        local ok, results = pcall(function()
            local notes = notesForReader()
            local sql = "SELECT id, name, filter FROM title"
            if notes then
                sql = sql .. " WHERE EXISTS (SELECT 1 FROM vocabulary WHERE title_id = title.id AND "
                    .. notes.completeCardCondition(conn) .. ")"
            end
            return conn:exec(sql)
        end)
        conn:close()
        if not ok then error(results) end

        local items = {}
        if not results then return items end

        for i = 1, #results.id do
            table.insert(items, {
                id = tonumber(results.id[i]),
                name = results.name[i],
                filter = tonumber(results.filter[i]) ~= 0
            })
        end
        return items
    end

    function DB:remove(item)
        assert(item.id, "Missing Vocabulary card ID")
        writeVocabulary(function(conn)
            local stmt = conn:prepare("DELETE FROM vocabulary WHERE id = ?")
            stmt:bind(item.id):step()
            stmt:close()
        end)
    end

    return DB
end
