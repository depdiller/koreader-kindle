local Device = require("device")
local DataStorage = require("datastorage")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local JSON = require("json")
local ReaderUI = require("apps/reader/readerui")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local function top()
    return UIManager:getTopmostVisibleWidget()
end

local function await(test, description)
    coroutine.yield(test, description)
end

local function gesture(name, point, direction)
    UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = point, direction = direction, time = time.now() }))
    UIManager:forceRePaint()
end

local function center(box)
    return Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) }
end

local function tap(button)
    UIManager:forceRePaint()
    gesture("tap", center(button.dimen))
end

local function viewerAction(widget, label)
    for _, row in ipairs(widget.buttons_table or widget.buttons) do
        for _, button in ipairs(row) do
            if button.text == label or button.action_label == label then return button end
        end
    end
end

local function reviewAction(widget, label)
    for _, row in ipairs(widget.layout) do
        for _, button in ipairs(row) do
            if button.text == label or button.action_label == label then return button end
        end
    end
end

local function state(view)
    local review = view._review or {
        queue = view.review_queue, index = view.review_index,
        item = view.review_item, revealed = view.review_revealed, stats = view.review_stats,
    }
    return {
        id = review.item and review.item.id, queue = review.queue, index = review.index, word = review.item and review.item.word or "",
        note = review.item and review.item.note or "", revealed = review.revealed == true,
        total = review.stats.total, correct = review.stats.correct,
    }
end

local function identical(a, b)
    if a.id ~= b.id or a.index ~= b.index or a.word ~= b.word or a.note ~= b.note or a.revealed ~= b.revealed
            or a.total ~= b.total or a.correct ~= b.correct or #a.queue ~= #b.queue then return false end
    for i, word in ipairs(a.queue) do
        if word ~= b.queue[i] then return false end
    end
    return true
end

local function withDatabase(action)
    local conn = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    local ok, err = pcall(action, conn)
    conn:close()
    assert(ok, err)
end

local function exec(sql)
    withDatabase(function(conn) conn:exec(sql) end)
end

local function trigger(sql)
    withDatabase(function(conn)
        local stmt = conn:prepare(sql)
        stmt:step()
        stmt:close()
    end)
end

local function snapshot(output, label)
    local path = output .. "/" .. label .. ".sqlite3"
    exec("VACUUM INTO '" .. path:gsub("'", "''") .. "'")
end

local function notification(label)
    for widget in UIManager:topdown_widgets_iter() do
        if widget.toast and widget.text == label then
            UIManager:close(widget)
            return
        end
    end
    error("Expected notification: " .. label)
end

local function startReview(reader)
    assert(reader:handleEvent(Event:new("ShowVocabBuilder")))
    local words = top()
    tap(assert(reviewAction(words, "Start review")))
    assert(words._view_mode == "card")
    return words
end

local function closeCard(card)
    card:onShowMenu()
    assert(viewerAction(top(), "Delete")).callback()
    local confirmation = top()
    assert(confirmation.text == "Delete this Vocabulary card?")
    confirmation.ok_callback()
    assert(not UIManager:isWidgetShown(card) and not UIManager:isWidgetShown(confirmation))
end

local function selectWord(reader, word, p)
    gesture("hold", p)
    local selected = assert(reader.highlight.selected_text, "Hold failed: " .. word)
    assert(selected.text == word, "Selected " .. selected.text .. " expected " .. word)
    return selected
end

local function writeAndGrade(reader, point, output)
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

local function locateWord(reader, label, page, index)
    if reader.paging then
        local native = reader.document:getTextBoxes(page)[1][index or 1]
        local box = reader.view:pageToScreenTransform(page, Geom:new{
            x = native.x0, y = native.y0, w = native.x1 - native.x0, h = native.y1 - native.y0,
        })
        return center(assert(box, "PDF word is outside the page"))
    end
    for y = 16, math.floor(Device.screen:getHeight() * 0.65), 8 do
        for x = 16, Device.screen:getWidth() - 16, 8 do
            local point = Geom:new{ x = x, y = y }
            local hit = reader.document:getWordFromPosition(point, true)
            if hit and hit.word == label then return point end
        end
    end
    error("Could not locate EPUB word " .. label)
end

local function position(reader)
    return {
        page = reader.paging and reader.paging.current_page or reader.rolling.current_page,
        xpointer = reader.rolling and reader.rolling.xpointer or "",
        history = #reader.link.location_stack,
    }
end

local function samePosition(a, b)
    return a.page == b.page and a.xpointer == b.xpointer and a.history == b.history
end

local function rangePart(pos)
    if type(pos) == "table" then return { pos.page, pos.x, pos.y } end
    assert(type(pos) == "string")
    return pos
end

local function signature(selected)
    return { selected.text, rangePart(selected.pos0), rangePart(selected.pos1) }
end

local function sameRange(a, b)
    for i = 1, 3 do
        if type(a[i]) == "table" then
            for coordinate = 1, 3 do
                if math.abs(a[i][coordinate] - b[i][coordinate]) > 1e-8 then return false end
            end
        elseif a[i] ~= b[i] then
            return false
        end
    end
    return true
end

local function waitForPassage(view)
    await(function()
        local pending = view.requests and view.requests.pending or view.page_request
        return view.image and not pending
    end, "Rendered source page")
end

local function saveImage(view, output, label)
    view.image:writePNG(output .. "/" .. label .. ".png")
end

local function detailCard(word, owner, reader, quote)
    assert(require("vocab_card")(word, owner, reader))
    local card = top()
    assert(card.title == word)
    assert(card.quote == "Before 【" .. quote .. "】 after", tostring(card.quote))
    return card
end

local function withMissing(path, replace, action)
    local backup = path .. ".source"
    assert(os.rename(path, backup))
    local ok, err = pcall(function()
        if replace then
            local file = assert(io.open(path, "wb"))
            file:write("A different book at the saved path.")
            file:close()
        end
        action()
    end)
    assert(os.rename(backup, path))
    assert(ok, err)
end

local function passage(reader, path, format, word, output)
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

return function(reader, point, output, finish)
    local current_time = os.time
    os.time = function(date) if date then return current_time(date) end return 1700000000 end
    local thread = coroutine.create(function()
        local result
        if os.getenv("KINDLE_VOCAB_FORMAL_CASE") == "write-and-grade" then
            result = writeAndGrade(reader, point, output)
        else
            local epub, pdf
            reader, epub = passage(reader, assert(os.getenv("KINDLE_VOCAB_EPUB")), "epub", "Anchorage", output)
            reader, pdf = passage(reader, assert(os.getenv("KINDLE_VOCAB_PDF")), "pdf", "Midway", output)
            reader:onClose()
            result = { epub = epub, pdf = pdf }
        end
        local file = assert(io.open(output .. "/vocab-review-passage.json", "w"))
        file:write(JSON.encode(result) .. "\n")
        file:close()
    end)
    local function complete(ok, error)
        os.time = current_time
        if ok then print("VOCAB_REVIEW_PASSAGE_OK") end
        finish(ok, error)
    end
    local function resume()
        local ok, test, description = coroutine.resume(thread)
        if not ok then
            complete(false, debug.traceback(thread, test))
        elseif coroutine.status(thread) == "dead" then
            complete(true)
        else
            local deadline = time.now() + time.s(15)
            local function poll()
                local checked, ready = pcall(test)
                if not checked then complete(false, ready)
                elseif ready then resume()
                elseif time.now() >= deadline then complete(false, "Timed out: " .. description)
                else UIManager:scheduleIn(0.05, poll) end
            end
            UIManager:scheduleIn(0.05, poll)
        end
    end
    resume()
end
