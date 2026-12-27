local Event = require("ui/event")
local JSON = require("json")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")

local location, review = ...
local detailCard = location.detailCard
local locateWord = location.locateWord
local position = location.position
local rangePart = location.rangePart
local samePosition = location.samePosition
local sameRange = location.sameRange
local saveImage = location.saveImage
local signature = location.signature
local waitForPassage = location.waitForPassage
local withMissing = location.withMissing
local exec = review.exec
local gesture = review.gesture
local identical = review.identical
local reviewAction = review.reviewAction
local selectWord = review.selectWord
local snapshot = review.snapshot
local startReview = review.startReview
local state = review.state
local tap = review.tap
local top = review.top

return function(reader, path, format, word, output)
    reader:onClose()
    ReaderUI:doShowReader(path)
    UIManager:forceRePaint()
    reader = assert(ReaderUI.instance)
    assert(reader.document.file == path)
    local expected_page = format == "pdf" and 3 or 1
    if reader.paging then reader.paging:onGotoPage(expected_page) end
    UIManager:forceRePaint()
    local point = locateWord(reader, word, expected_page)
    local captured = selectWord(reader, word, point)
    if reader.paging then
        gesture("hold_pan", locateWord(reader, word, expected_page, 2))
        captured = assert(reader.highlight.selected_text)
        assert(captured.text == "Midway continues", captured.text)
    end
    local quote = captured.text
    local native = signature(captured)
    local location = position(reader)
    local notes = require("vocab_notes")
    G_reader_settings:saveSetting("vocabulary_builder", { with_context = false })
    local entry = notes.capture(word, "Saved definition for " .. word, reader, captured)
    entry.prev_context, entry.next_context = "Before ", " after"
    assert(entry.source and notes.saveDefinition(entry))
    exec("UPDATE vocabulary SET due_time=1700003600")
    exec("UPDATE vocabulary SET due_time=0 WHERE word='" .. word .. "'")
    snapshot(output, format .. "-saved")

    local words = startReview(reader)
    tap(assert(reviewAction(words, "Show answer")))
    local initial = state(words)
    assert(initial.word == word and initial.revealed)
    local result = { initial = initial, origin = location, selection = native }
    local function recordReturn(owner, view)
        local restored = {
            position = position(reader), selection = signature(assert(reader.highlight.selected_text)),
            review = state(words),
        }
        assert(top() == owner and not UIManager:isWidgetShown(view), "Passage lost the initiating window")
        assert(samePosition(location, restored.position), "Passage moved the live reader")
        assert(sameRange(native, restored.selection), "Passage disturbed the temporary selection")
        assert(identical(initial, restored.review), "Passage changed Review queue")
        return restored
    end
    local function openAndTurn(owner, button, label)
        button()
        local view = assert(owner._book_passage)
        assert(top() == view and view.page == expected_page)
        waitForPassage(view)
        local observed = { quote, rangePart(view.source_range[1]), rangePart(view.source_range[2]) }
        assert(sameRange(native, observed), "Source preview opened a different range: "
            .. JSON.encode({ input = native, preview = observed }))
        result[label .. "_range"] = observed
        saveImage(view, output, format .. "-" .. label .. "-first")
        local next_page = reader.document:getNextPage(expected_page)
        assert(next_page > expected_page, "The fixture lacks a subsequent page")
        tap(view.next_button)
        waitForPassage(view)
        assert(view.page == next_page and view.page_label.text == "Page " .. next_page)
        result[label .. "_pages"] = { expected_page, view.page }
        saveImage(view, output, format .. "-" .. label .. "-next")
        return view
    end

    local plain = require("kindle_vocab_passage").show(words, reader, expected_page, reader.document:getPageCount(),
        function() return true end, {})
    waitForPassage(plain)
    saveImage(plain, output, format .. "-unhighlighted")
    tap(plain.close_button)
    assert(top() == words)

    local card = detailCard(word, words, reader, quote)
    local view = openAndTurn(card, function() tap(assert(card.source_action)) end, "card")
    tap(view.close_button)
    result.card_return = recordReturn(card, view)
    card:onClose()

    view = openAndTurn(words, function() tap(assert(reviewAction(words, "View in book"))) end, "review")
    withMissing(path, true, function()
        tap(view.previous_button)
        assert(not view.image and view.status.text == "This passage is no longer available.",
            "Passage kept displaying a replaced source")
        result.replaced_open = view.status.text
        tap(view.close_button)
        result.review_return = recordReturn(words, view)
        assert(not reviewAction(words, "View in book") or not reviewAction(words, "View in book").enabled)
        local replaced_card = detailCard(word, words, reader, quote)
        assert(not replaced_card.source_action and not replaced_card.open_source)
        result.replaced_quote = replaced_card.quote
        replaced_card:onClose()
    end)

    withMissing(path, false, function()
        local absent_card = detailCard(word, words, reader, quote)
        assert(not absent_card.source_action and not absent_card.open_source)
        result.missing_quote = absent_card.quote
        absent_card:onClose()
    end)
    words:onClose()
    -- A well-formed legacy position outside the document cannot open a passage.
    local legacy = JSON.decode(entry.source)
    legacy[3], legacy[7] = reader.paging and 999999 or "/not/a/valid/xpointer", nil
    local encoded = JSON.encode(legacy)
    exec("UPDATE vocabulary SET source='" .. encoded:gsub("'", "''") .. "' WHERE word='" .. word .. "'")
    words = startReview(reader)
    tap(assert(reviewAction(words, "Show answer")))
    assert(not reviewAction(words, "View in book"))
    local old_card = detailCard(word, words, reader, quote)
    assert(not old_card.source_action and not old_card.open_source)
    result.legacy_quote = old_card.quote
    old_card:onClose()
    words:onClose()
    -- A missing position makes the row incomplete. It must not be offered for review.
    legacy[3] = JSON.null
    exec("UPDATE vocabulary SET source='" .. JSON.encode(legacy):gsub("'", "''") .. "' WHERE word='" .. word .. "'")
    assert(#assert(notes.getCards(word)) == 0)
    assert(reader:handleEvent(Event:new("ShowVocabBuilder")))
    words = top()
    for _, row in ipairs(words._list_items or {}) do assert(row.word ~= word) end
    local start = reviewAction(words, "Start review")
    if start then
        tap(start)
        assert((words._review and words._review.status or words._review_status) == "empty")
    end
    assert(not reviewAction(words, "Show answer"))
    words:onClose()
    exec("UPDATE vocabulary SET source='" .. entry.source:gsub("'", "''") .. "' WHERE word='" .. word .. "'")
    return reader, result
end
