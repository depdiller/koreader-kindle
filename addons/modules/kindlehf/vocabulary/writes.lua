local Writes = {}

function Writes.new(SQLite, open, db_location, now, completeCards)
    local writes = {}

    local function deleteSelected(stmt, ids)
        for _, id in ipairs(ids) do
            stmt:bind(id)
            stmt:step()
            stmt:clearbind():reset()
        end
    end

    function writes.deleteCards(ids)
        return SQLite.inTransaction(open, db_location, function(conn)
            SQLite.withStatement(conn, "DELETE FROM vocabulary WHERE id = ?", deleteSelected, ids)
            return true
        end)
    end

    function writes.saveReview(DB, item, is_got)
        return SQLite.inTransaction(open, db_location, function(conn)
            -- Grade the card that was shown, even if another device synced during Review.
            local reviewed = {
                review_count = item.review_count, streak_count = item.streak_count,
                review_time = item.review_time, due_time = item.due_time,
            }
            DB:gotOrForgot(reviewed, is_got)
            SQLite.runStatement(conn, [[
                UPDATE vocabulary
                SET review_count = ?, streak_count = ?, review_time = ?, due_time = ?
                WHERE id = ? AND create_time = ? AND review_time IS ? AND due_time = ?
                    AND COALESCE(review_count, 0) = ? AND COALESCE(streak_count, 0) = ?
                    AND word IS ? AND prev_context IS ? AND next_context IS ? AND highlight IS ?
                    AND (SELECT name FROM title WHERE id = vocabulary.title_id) IS ?
                    AND note IS ? AND source IS ? AND definition_kind IS ? AND definition_word IS ?
                    AND COALESCE((SELECT filter FROM title WHERE id = vocabulary.title_id), 1) = 1
            ]], reviewed.review_count, reviewed.streak_count, reviewed.review_time, reviewed.due_time,
                item.id, item.create_time, item.review_time, item.due_time, item.review_count, item.streak_count,
                item.word, item.prev_context, item.next_context, item.highlight, item.book_title,
                item.note, item.source, item.definition_kind, item.definition_word)
            return tonumber(conn:rowexec("SELECT changes()")) == 1
        end)
    end

    function writes.resetProgress()
        return SQLite.inTransaction(open, db_location, function(conn)
            SQLite.runStatement(conn,
                "UPDATE vocabulary SET review_count = 0, streak_count = 0, due_time = ? WHERE "
                .. completeCards(conn), now())
            return true
        end)
    end

    return writes
end

return Writes
