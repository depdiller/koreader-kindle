local Queries = {}

function Queries.new(SQLite, open, db_location, lowercase, now, completeCards)
    local query = {}

    local function readVocabulary(action)
        local opened, conn = pcall(open, db_location, "ro")
        if not opened then return nil, conn end
        local ok, result = pcall(action, conn)
        pcall(conn.close, conn)
        if not ok then return nil, result end
        return result
    end

    function query.getWords(text)
        return readVocabulary(function(conn)
            local results = conn:exec([[
                SELECT vocabulary.id AS card_id, word, COALESCE(title.name, '') AS book_title, due_time,
                    CASE WHEN count(*) OVER (PARTITION BY word) > 1 THEN substr(note, 1, 200) ELSE '' END AS excerpt
                FROM vocabulary LEFT JOIN title ON title_id = title.id
                WHERE COALESCE(filter, 1) = 1 AND ]] .. completeCards(conn) .. [[
                ORDER BY create_time DESC, word, vocabulary.id
            ]])
            local items = {}
            local needle = text and lowercase(text, true) or ""
            for i, word in ipairs(results and results.word or {}) do
                if needle == "" or lowercase(word, true):find(needle, 1, true) then
                    table.insert(items, {
                        id = results.card_id[i], word = word, book_title = results.book_title[i],
                        due_time = tonumber(results.due_time[i]), excerpt = results.excerpt[i],
                    })
                end
            end
            return items
        end)
    end

    function query.getDueCardIds(cutoff)
        return readVocabulary(function(conn)
            local results = conn:exec([[
                SELECT vocabulary.id AS card_id FROM vocabulary LEFT JOIN title ON title_id = title.id
                WHERE COALESCE(filter, 1) = 1 AND ]] .. completeCards(conn) .. [[
                AND due_time <= ]] .. cutoff .. [[ ORDER BY due_time, word, vocabulary.id
            ]])
            return results and results.card_id or {}
        end)
    end

    function query.getReviewCard(id, cutoff)
        return readVocabulary(function(conn)
            local row = SQLite.runStatement(conn, [[
                SELECT word, create_time, review_time, due_time, review_count, streak_count,
                    note, source, prev_context, next_context, highlight, title.name, definition_kind, definition_word
                FROM vocabulary LEFT JOIN title ON title_id = title.id
                WHERE vocabulary.id = ? AND due_time <= ? AND COALESCE(filter, 1) = 1
                    AND ]] .. completeCards(conn), id, cutoff)
            if not row then return false end
            return {
                id = id, word = row[1], create_time = tonumber(row[2]),
                review_time = tonumber(row[3]), due_time = tonumber(row[4]),
                review_count = tonumber(row[5]) or 0, streak_count = tonumber(row[6]) or 0,
                note = row[7], source = row[8], prev_context = row[9], next_context = row[10],
                highlight = row[11], book_title = row[12], definition_kind = row[13], definition_word = row[14],
            }
        end)
    end

    function query.summary()
        return readVocabulary(function(conn)
            local cutoff = now()
            local count, due, next_due = conn:rowexec([[
                SELECT count(*),
                    sum(CASE WHEN COALESCE(filter, 1) = 1 AND due_time <= ]] .. cutoff .. [[ THEN 1 ELSE 0 END),
                    min(CASE WHEN COALESCE(filter, 1) = 1 AND due_time > ]] .. cutoff .. [[ THEN due_time END)
                FROM vocabulary LEFT JOIN title ON title_id = title.id
                WHERE ]] .. completeCards(conn))
            return { count = tonumber(count) or 0, due = tonumber(due) or 0, next_due = tonumber(next_due) }
        end)
    end

    return query
end

return Queries
