local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")

local review = ...
local await = review.await
local center = review.center
local closeCard = review.closeCard
local exec = review.exec
local gesture = review.gesture
local identical = review.identical
local notification = review.notification
local reviewAction = review.reviewAction
local selectWord = review.selectWord
local snapshot = review.snapshot
local startReview = review.startReview
local state = review.state
local tap = review.tap
local top = review.top
local trigger = review.trigger

return function(reader, point, output)
    local trace = {}
    reader.doc_props.title, reader.doc_props.authors = "Vocabulary Test Book", "Test Author"
    local book = assert(io.open(reader.document.file, "rb"))
    local copy = assert(io.open(output .. "/test-book.txt", "wb"))
    copy:write(book:read("*a"))
    copy:close()
    book:close()
    local highlight = reader.highlight
    local selection = selectWord(reader, "Reader", point)
    local entry = require("vocab_notes").capture("Reader", nil, reader, selection)
    gesture("hold_release", point)
    local dialog = assert(highlight.highlight_dialog)
    local dictionary
    for i, row in ipairs(dialog.buttons) do
        for j, button in ipairs(row) do
            if button.icon == "hl.dict" then dictionary = dialog.buttontable.buttons_layout[i][j] end
        end
    end
    tap(assert(dictionary, "Missing Dictionary action in Highlight"))
    await(function()
        local popup = reader.dictionary.dict_window
        return popup and UIManager:isWidgetShown(popup)
    end, "Dictionary lookup")
    local popup = reader.dictionary.dict_window
    local action = assert(popup.button_table:getButtonById("vocabulary"))
    assert(action.text == "Add to Vocabulary")
    snapshot(output, "before-add")
    trigger([[CREATE TRIGGER reject_add BEFORE INSERT ON vocabulary
        BEGIN SELECT RAISE(ABORT, 'fixture blocked add'); END]])
    tap(action)
    notification("Unable to add to Vocabulary.")
    assert(action.text == "Add to Vocabulary")
    snapshot(output, "failed-add")
    exec("DROP TRIGGER reject_add")
    tap(action)
    assert(action.text == "Add to Vocabulary" and popup._vocabulary_card_count == 1)
    snapshot(output, "added")
    popup:openVocabularyCards()
    local card = top()
    assert(card.title == "Reader" and card.text:find("person", 1, true))
    trace.dictionary = card.title
    card:onClose()
    popup:onClose()

    local Viewer = require("koassistant_chatgptviewer")
    local function byKind(kind)
        local current = top()
        if current.item.definition_kind ~= kind then
            tap(current.next_card)
            current = top()
        end
        assert(current.item.definition_kind == kind)
        return current
    end
    local history = require("koassistant_message_history"):new()
    history:addAssistantMessage("An offline answer for the Vocabulary fixture.")
    local viewer = Viewer:new{
        original_history = history, _vocabulary_entry = entry,
        title = "Quick Define", text = "An offline answer for the Vocabulary fixture.",
        original_highlighted_text = "AI fixture", _ui = reader,
        configuration = { features = { dictionary_view = true, minimal_buttons = true, vocab_word_auto_added = true } },
    }
    UIManager:show(viewer)
    local add_ai = assert(viewer.button_table:getButtonById("vocab_add"))
    assert(add_ai.text == "Add to Vocabulary")
    tap(add_ai)
    tap(assert(top().button_table:getButtonById("add_new_card")))
    notification("Added 'Reader' to vocabulary")
    snapshot(output, "assistant-full")
    Viewer.buildTextSelectionPopup("Offline selected AI definition", {
        owner = viewer, ui = reader, vocabulary_entry = entry, original_highlighted_text = "AI fixture",
    })
    tap(assert(top():getButtonById("save_definition")))
    tap(assert(byKind("ai").button_table:getButtonById("replace_card")))
    notification("Definition saved to Vocabulary.")
    snapshot(output, "assistant")
    viewer:openVocabularyCards()
    card = byKind("ai")
    assert(card.title == "Reader" and card.item.note == "Offline selected AI definition")
    trace.assistant = card.title
    card:onClose()
    viewer:onClose()

    -- A long answer exercises scrolling. The source and scheduling columns remain intact.
    local text = "The definition scrolls without grading. " .. string.rep("A longer explanation for Review. ", 75)
    exec("UPDATE vocabulary SET due_time=1, note='" .. text .. "' WHERE definition_kind='dictionary'")
    exec("UPDATE vocabulary SET due_time=2, review_count=2, streak_count=2 WHERE definition_kind='ai'")
    local words = startReview(reader)
    assert(state(words).word == "Reader")
    tap(assert(reviewAction(words, "Show answer")))
    local original = state(words)
    trace.revealed = original
    snapshot(output, "before-grade")
    local body = assert(words.review_answer_widget)
    local first_line = body.text_widget.virtual_line_num
    for _, direction in ipairs({ "west", "east", "north" }) do
        gesture("swipe", center(body.dimen), direction)
        assert(identical(original, state(words)))
    end
    trace.scrolled = body.text_widget.virtual_line_num > first_line
    assert(trace.scrolled, "The Review gesture did not scroll the answer")
    snapshot(output, "after-gestures")

    trigger([[CREATE TRIGGER reject_grade BEFORE UPDATE OF review_count ON vocabulary
        BEGIN SELECT RAISE(ABORT, 'fixture blocked grade'); END]])
    local remembered = assert(reviewAction(words, "Remembered"))
    tap(remembered)
    notification("Unable to save review progress.")
    trace.failed = state(words)
    assert(identical(original, trace.failed))
    snapshot(output, "failed-grade")
    exec("DROP TRIGGER reject_grade")

    exec("UPDATE vocabulary SET note='Revised answer' WHERE definition_kind='dictionary'")
    tap(remembered)
    notification("This card changed. Show the answer again.")
    trace.stale = state(words)
    assert(trace.stale.index == original.index and trace.stale.total == 0
        and trace.stale.note == "Revised answer" and not trace.stale.revealed)
    snapshot(output, "stale-grade")
    tap(assert(reviewAction(words, "Show answer")))
    tap(assert(reviewAction(words, "Remembered")))
    trace.remembered = state(words)
    assert(trace.remembered.word == "Reader" and trace.remembered.id ~= original.id and trace.remembered.total == 1 and trace.remembered.correct == 1)
    snapshot(output, "remembered")
    assert(remembered.callback)()
    assert(identical(trace.remembered, state(words)), "Stale button graded the following card")
    tap(assert(reviewAction(words, "Show answer")))
    tap(assert(reviewAction(words, "Again")))
    trace.again = state(words)
    assert(trace.again.total == 2 and trace.again.correct == 1)
    words:onClose()
    snapshot(output, "review-closed")

    assert(require("vocab_card")("Reader", reader, reader))
    closeCard(byKind("dictionary"))
    local neighbor = top()
    assert(neighbor.item.id == trace.remembered.id)
    neighbor:onClose()
    snapshot(output, "deleted")

    -- Offline provider response travels through the real Translator selection actions.
    selectWord(reader, "Reader", point)
    gesture("hold_release", point)
    local Trapper = require("ui/trapper")
    local query = Trapper.dismissableRunInSubprocess
    Trapper.dismissableRunInSubprocess = function()
        return true, { { { "Fixture means example.", "Reader" } }, nil, "en" }
    end
    local ok, err = pcall(require("ui/translator")._showTranslation, require("ui/translator"), "Reader", true, "en", "en", true)
    Trapper.dismissableRunInSubprocess = query
    assert(ok, err)
    viewer = top()
    UIManager:forceRePaint()
    local inner = viewer.scroll_text_w.text_widget
    local x, y = inner:_getXYForCharPos(3)
    local target = Geom:new{ x = inner.dimen.x + x, y = inner.dimen.y + y + 3 }
    gesture("hold", target)
    gesture("hold_release", target)
    assert(viewer.selected_translation == "Fixture")
    tap(assert(viewer.button_table:getButtonById("save_definition")))
    tap(assert(top().button_table:getButtonById("add_new_card")))
    notification("Definition saved to Vocabulary.")
    snapshot(output, "translator")
    viewer:onClose()
    assert(require("vocab_card")("Reader", reader, reader))
    card = byKind("translate")
    assert(card.title == "Reader" and card.text:find("Fixture", 1, true))
    trace.translator = card.title
    card:onClose()
    reader:onClose()
    snapshot(output, "reader-closed")
    return trace
end
