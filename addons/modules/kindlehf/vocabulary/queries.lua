local Queries = {}

function Queries.runStatement(conn, sql, ...)
    local stmt = conn:prepare(sql)
    stmt:bind(...)
    local ok, row = pcall(stmt.step, stmt)
    stmt:close()
    if not ok then error(row, 0) end
    return row
end

function Queries.new(open, db_location, lowercase, now)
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
                SELECT word, due_time, title.name as book_title FROM vocabulary
                LEFT JOIN title ON title_id = title.id
                WHERE COALESCE(filter, 1) = 1 ORDER BY create_time DESC, word
            ]])
            local items = {}
            local needle = text and lowercase(text, true) or ""
            for i, word in ipairs(results and results.word or {}) do
                if needle == "" or lowercase(word, true):find(needle, 1, true) then
                    table.insert(items, {
                        word = word, book_title = results.book_title[i], due_time = tonumber(results.due_time[i]),
                    })
                end
            end
            return items
        end)
    end

    function query.getDueWords(cutoff)
        return readVocabulary(function(conn)
            local results = conn:exec([[
                SELECT word FROM vocabulary LEFT JOIN title ON title_id = title.id
                WHERE COALESCE(filter, 1) = 1 AND due_time <= ]] .. cutoff .. [[ ORDER BY due_time, word
            ]])
            return results and results.word or {}
        end)
    end

    function query.getReviewCard(word, cutoff)
        return readVocabulary(function(conn)
            local row = Queries.runStatement(conn, [[
                SELECT create_time, review_time, due_time, review_count, streak_count,
                    note, source, prev_context, next_context, highlight, title.name
                FROM vocabulary LEFT JOIN title ON title_id = title.id
                WHERE word = ? AND due_time <= ? AND COALESCE(filter, 1) = 1
            ]], word, cutoff)
            if not row then return false end
            return {
                word = word, create_time = tonumber(row[1]), review_time = tonumber(row[2]), due_time = tonumber(row[3]),
                review_count = tonumber(row[4]) or 0, streak_count = tonumber(row[5]) or 0,
                note = row[6], source = row[7], prev_context = row[8], next_context = row[9],
                highlight = row[10], book_title = row[11],
            }
        end)
    end

    function query.summary()
        return readVocabulary(function(conn)
            local count, due, next_due = conn:rowexec([[
                SELECT count(*),
                    sum(CASE WHEN COALESCE(filter, 1) = 1 AND due_time <= ]] .. now() .. [[ THEN 1 ELSE 0 END),
                    min(CASE WHEN COALESCE(filter, 1) = 1 AND due_time > ]] .. now() .. [[ THEN due_time END)
                FROM vocabulary LEFT JOIN title ON title_id = title.id
            ]])
            return { count = tonumber(count) or 0, due = tonumber(due) or 0, next_due = tonumber(next_due) }
        end)
    end

    return query
end

return Queries
