local Writes = {}

function Writes.new(SQLite, open, db_location, now)
    local writes = {}

    local function inTransaction(action, ...)
        local conn
        local started = false
        local ok, result = pcall(function(...)
            conn = open(db_location, "rw")
            conn:exec("BEGIN IMMEDIATE")
            started = true
            local outcome = action(conn, ...)
            conn:exec("COMMIT")
            return outcome
        end, ...)
        local cleanup_problem
        if conn then
            if started and not ok then
                local rolled_back, problem = pcall(conn.exec, conn, "ROLLBACK")
                if not rolled_back then cleanup_problem = problem end
            end
            local closed, problem = pcall(conn.close, conn)
            if not closed then
                cleanup_problem = cleanup_problem and (tostring(cleanup_problem) .. "; " .. tostring(problem)) or problem
            end
        end
        if not ok then return nil, result, cleanup_problem end
        return result, nil, cleanup_problem
    end

    local function deleteSelected(stmt, words)
        for _, word in ipairs(words) do
            stmt:bind(word)
            stmt:step()
            stmt:clearbind():reset()
        end
    end

    function writes.deleteWords(words)
        return inTransaction(function(conn)
            SQLite.withStatement(conn, "DELETE FROM vocabulary WHERE word = ?", deleteSelected, words)
            return true
        end)
    end

    function writes.saveReview(DB, item, is_got)
        return inTransaction(function(conn)
            -- Grade the card that was shown, even if another device synced during Review.
            local reviewed = {
                word = item.word, review_count = item.review_count, streak_count = item.streak_count,
                review_time = item.review_time, due_time = item.due_time,
            }
            DB:gotOrForgot(reviewed, is_got)
            SQLite.runStatement(conn, [[
                UPDATE vocabulary
                SET review_count = ?, streak_count = ?, review_time = ?, due_time = ?
                WHERE word = ? AND create_time = ? AND review_time IS ? AND due_time = ?
                    AND COALESCE(review_count, 0) = ? AND COALESCE(streak_count, 0) = ?
                    AND note IS ? AND source IS ?
                    AND COALESCE((SELECT filter FROM title WHERE id = vocabulary.title_id), 1) = 1
            ]], reviewed.review_count, reviewed.streak_count, reviewed.review_time, reviewed.due_time,
                item.word, item.create_time, item.review_time, item.due_time, item.review_count, item.streak_count,
                item.note, item.source)
            return tonumber(conn:rowexec("SELECT changes()")) == 1
        end)
    end

    function writes.resetProgress()
        return inTransaction(function(conn)
            SQLite.runStatement(conn,
                "UPDATE vocabulary SET review_count = 0, streak_count = 0, due_time = ?", now())
            return true
        end)
    end

    return writes
end

return Writes
