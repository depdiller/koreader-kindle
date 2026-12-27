local DataStorage = require("datastorage")
local Device = require("device")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")

local fixture = ...
local baseline = fixture.baseline
local tap = fixture.controls.tap
local widgetAction = fixture.controls.widgetAction
local dismissNotification = fixture.lookup.dismissNotification
local reviewState = fixture.state.reviewState
local vocabularyRow = fixture.state.vocabularyRow
local checkReviewGeometry = fixture.toolbar.checkReviewGeometry

return function(words, output, db_path, updated, grade, long_word)
    local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    db:execsql([[
                CREATE TRIGGER reject_review BEFORE UPDATE OF review_count ON vocabulary
                BEGIN SELECT RAISE(FAIL, 'test rejection'); END;
            ]])
    grade.callback()
    dismissNotification("Unable to save review progress.")
    assert(vocabularyRow("Reader")[9] == updated[9] and reviewState(words).revealed
        and reviewState(words).stats.total == 0, "A failed review write advanced the card or changed its schedule")
    db:exec("DROP TRIGGER reject_review")
    db:exec("UPDATE vocabulary SET due_time = " .. (os.time() + 3600) .. " WHERE word = 'Postponed Review fixture'")
    local earliest_due = os.time() + 30 * 60
    UIManager:forceRePaint()
    tap(grade.dimen.x, grade.dimen.y + math.floor(grade.dimen.h / 2))
    assert(reviewState(words).stats.correct == 1, "The near edge of Remembered did not record the correct grade")
    grade.callback()
    local reviewed = assert(vocabularyRow("Reader"))
    assert(tonumber(reviewed[9]) == tonumber(updated[9]) + 1 and tonumber(reviewed[8]) >= earliest_due
        and tonumber(reviewed[8]) <= os.time() + 30 * 60 and reviewState(words).stats.total == 1,
        "Retry or repeat changed the native grading result")
    assert(reviewState(words).index == 3 and reviewState(words).item.word == "Next Review fixture" and not reviewState(words).revealed,
        "A card postponed during Review entered the session or the next card was revealed")
    assert(not words.review_quote_widget, "Whitespace-only context must not render a quote")
    widgetAction(words, "Show answer").callback()
    grade.callback()
    assert(reviewState(words).stats.total == 1, "The previous card's callback graded the next card")
    local next_grade = words.layout[#words.layout][2]
    db:exec("UPDATE vocabulary SET note = 'Updated elsewhere' WHERE word = 'Next Review fixture'")
    next_grade.callback()
    dismissNotification("This card changed. Show the answer again.")
    assert(reviewState(words).item.note == "Updated elsewhere" and not reviewState(words).revealed
        and tonumber(vocabularyRow("Next Review fixture")[9]) == 0 and reviewState(words).stats.total == 1,
        "A concurrent definition update was graded without revealing the new answer")
    widgetAction(words, "Show answer").callback()
    next_grade = words.layout[#words.layout][2]
    db:exec("UPDATE vocabulary SET due_time = " .. (os.time() + 3600) .. " WHERE word = 'Next Review fixture'")
    db:close()
    next_grade.callback()
    assert(tonumber(vocabularyRow("Next Review fixture")[9]) == 0 and reviewState(words).stats.total == 1
        and reviewState(words).status == "done", "A concurrently rescheduled card was graded again")
    widgetAction(words, "Back to Words").callback()
    -- Replay the empty queue at the grading instant already verified above.
    -- One second of rendering latency otherwise turns 30m into 29m.
    local start = widgetAction(words, "Start review").callback
    local clock, graded_at = os.time, tonumber(reviewed[8]) - 30 * 60
    os.time = function(date) if date then return clock(date) end return graded_at end
    local opened, problem = pcall(start)
    os.time = clock
    if not opened then error(problem, 0) end
    assert(reviewState(words).status == "empty" and words.title_bar.title_widget.text == "No cards due")
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-no-due.png")
    widgetAction(words, "Back to Words").callback()
    db = SQ3.open(db_path)
    local stmt = db:prepare("UPDATE vocabulary SET due_time=0 WHERE word=?")
    stmt:bind(long_word):step()
    stmt:close()
    db:close()
    words:reloadItems()
    widgetAction(words, "Start review").callback()
    assert(reviewState(words).item.word == long_word)
    widgetAction(words, "Show answer").callback()
    local answer = words.review_answer_widget
    assert(answer and answer.text:find("Definition with extended notes.", 1, true))
    if not baseline then
        local text = answer.text_widget or answer
        assert(text.text:find(long_word, 1, true) and text._ptf_char_is_bold[1],
            "Review lost the visible heading for the full headword")
    end
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-review-long-word.png")
    checkReviewGeometry(words, output, "review-ratings-long")
    local long_grades = words.layout[#words.layout]
    local again_edge = long_grades[1].dimen
    local earliest_again = os.time() + 5 * 60
    tap(again_edge.x + again_edge.w - 1, again_edge.y + math.floor(again_edge.h / 2))
    local forgotten = assert(vocabularyRow(long_word))
    assert(tonumber(forgotten[9]) == 0 and tonumber(forgotten[8]) >= earliest_again
        and tonumber(forgotten[8]) <= os.time() + 5 * 60
        and reviewState(words).stats.total == 1 and reviewState(words).stats.correct == 0,
        "The near edge of Again did not record the expected grade exactly once")
    widgetAction(words, "Back to Words").callback()
    db = SQ3.open(db_path)
    db:exec("UPDATE title SET filter = 0")
    db:close()
    words:reloadItems()
    assert(#words._list_items == 0 and words.title_bar.title_widget.text == "No words in these books")
    widgetAction(words, "Filter books")
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-filter-empty.png")
    db = SQ3.open(db_path)
    db:exec("UPDATE title SET filter = 1")
    db:close()
    words:onClose()
end
