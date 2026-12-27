local Blitbuffer = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local Device = require("device")
local Event = require("ui/event")
local Size = require("ui/size")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")

local fixture, checkLongCard, checkSearch, checkReviewScroll, checkReviewGrade, checkNestedLookup = ...
local baseline = fixture.baseline
local deleteCard = fixture.controls.deleteCard
local tapCenter = fixture.controls.tapCenter
local viewerAction = fixture.controls.viewerAction
local vocabularyInputDialog = fixture.controls.vocabularyInputDialog
local widgetAction = fixture.controls.widgetAction
local dictionary_source_caption = fixture.dictionary_source_caption
local dismissNotification = fixture.lookup.dismissNotification
local openDictionaryCard = fixture.lookup.openDictionaryCard
local selectDefinition = fixture.lookup.selectDefinition
local tapBox = fixture.lookup.tapBox
local reviewState = fixture.state.reviewState
local vocabularyRow = fixture.state.vocabularyRow
local checkDictionaryToolbar = fixture.toolbar.checkDictionaryToolbar

return function(session)
    local reader, popup = session.reader, session.popup
    local output, finish = session.output, session.finish
    local button, ai = session.button, session.ai
    local vocab_width, ai_x = session.vocab_width, session.ai_x

    local annotations = #reader.annotation.annotations
    local notes = assert(package.loaded.vocab_notes)
    local menu = selectDefinition(popup)
    Device.screen:shot(output .. "/dictionary-selection.png")
    local note = assert(menu:getButtonById("book_note"))
    tapBox(note.dimen)
    local editor
    for widget in UIManager:topdown_widgets_iter() do
        if widget._input_widget then editor = widget; break end
    end
    assert(editor and #reader.annotation.annotations == annotations + 1
        and editor:getInputText() == "person", "Dictionary selection did not open a populated book note")
    local close
    for _, row in ipairs(editor.button_table.buttons_layout) do
        for _, button in ipairs(row) do
            if button.text == "Cancel" then close = button end
        end
    end
    assert(close, "Dictionary note editor has no Cancel").callback()
    assert(#reader.annotation.annotations == annotations, "Cancelling a Dictionary note kept a blank annotation")
    menu = selectDefinition(popup)
    local save = assert(menu:getButtonById("save_definition"))
    local save_definition = notes.saveDefinition
    notes.saveDefinition = function() return nil, "injected definition write failure" end
    local ok, err = pcall(save.callback)
    notes.saveDefinition = save_definition
    assert(ok, err)
    dismissNotification("Unable to save the definition.")
    assert(not vocabularyRow("Reader") and UIManager:isWidgetShown(menu))
    save.callback()
    dismissNotification("Definition saved to Vocabulary.")
    local row = assert(vocabularyRow("Reader"), "First definition did not save")
    assert(row[2] == "Test book - Test author" and row[3] == "person")
    assert(row[4] == nil and row[5] == nil and row[6] == nil and row[7],
        "A definition lost its source or stored surrounding context with Save context off")
    assert(#reader.annotation.annotations == annotations, "Vocabulary created a book note")
    assert(button.text == "Add to Vocabulary" and popup._vocabulary_saved
        and row[11] == "dictionary" and row[12] == "Reader")
    UIManager:forceRePaint()
    checkDictionaryToolbar(popup, output, "saved", true)
    assert(button.dimen.w == vocab_width and ai.dimen.x == ai_x, "Definition save moved Dictionary actions")

    selectDefinition(popup):getButtonById("save_definition").callback()
    local comparison = UIManager:getTopmostVisibleWidget()
    if comparison.comparison then comparison.button_table:getButtonById("add_new_card").callback() end
    dismissNotification("Definition saved to Vocabulary.")
    local twins = assert(notes.getCards("Reader"))
    assert(#twins == 2 and twins[1].id ~= twins[2].id and twins[1].note == twins[2].note
        and twins[1].source == twins[2].source, "Separate saves of the same fragment should create two cards")
    local second = twins[1].id == row[10] and twins[2] or twins[1]
    local duplicate_db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    local remove_twin = duplicate_db:prepare("DELETE FROM vocabulary WHERE id = ?")
    remove_twin:bind(second.id):step()
    remove_twin:close()
    duplicate_db:close()
    popup:refreshVocabularyAction()
    local original = reader.highlight.selected_text
    reader.highlight.selected_text = {text = "Unrelated"}
    local stale = selectDefinition(popup)
    assert(not stale:getButtonById("book_note"), "Dictionary offered a note for an unrelated selection")
    stale:onClose()
    reader.highlight.selected_text = original

    openDictionaryCard(popup)
    local card_to_edit = UIManager:getTopmostVisibleWidget()
    viewerAction(card_to_edit, "Edit definition").callback()
    local initial_editor = vocabularyInputDialog("Definition")
    assert(initial_editor:getInputText() == "person", "The source label became part of the editable text")
    initial_editor:setInputText("Replacement")
    initial_editor.button_table:getButtonById("save_definition").callback()
    dismissNotification("Definition saved to Vocabulary.")
    local updated = assert(vocabularyRow("Reader"))
    assert(updated[3] == "Replacement" and updated[7] == row[7] and updated[8] == row[8]
        and updated[9] == row[9] and updated[10] == row[10] and updated[11] == row[11]
        and updated[12] == row[12], "Editing changed the saved identity, source or schedule")
    local updated_card = UIManager:getTopmostVisibleWidget()
    assert(updated_card ~= popup and updated_card.scroll_text_w.text_widget.definition_source.text == dictionary_source_caption
        and updated_card.item.note == "Replacement")
    updated_card:onClose()

    local gap = math.ceil(2.5 * (Device.display_dpi or Device.screen:getDPI()) / 25.4)
    local function checkDictionaryCardFrame(card)
        local outer, inner = popup.dict_frame.dimen, card.frame.dimen
        local min_gap = baseline and Size.padding.large or gap
        assert(inner.x >= outer.x + min_gap and inner.x + inner.w <= outer.x + outer.w - min_gap,
            "The Dictionary and card frames crowd each other")
    end
    UIManager:forceRePaint()
    openDictionaryCard(popup)
    local card = UIManager:getTopmostVisibleWidget()
    assert(card.title == "Reader" and card.text:find("Replacement", 1, true))
    UIManager:forceRePaint()
    checkDictionaryCardFrame(card)
    local dictionary_card_frame = card.frame.dimen:copy()
    Device.screen:shot(output .. "/vocabulary-dictionary-card.png")
    assert(not card.quote and not card.source_quote and not card.source_action,
        "The card must omit its quote with Save context off")
    tapCenter(card.titlebar.left_button.dimen)
    local card_menu = UIManager:getTopmostVisibleWidget()
    UIManager:forceRePaint()
    tapCenter(assert(card_menu:getButtonById("view_in_book")).dimen)
    local passage = assert(card._book_passage, "The card menu should open the saved book position")
    assert(UIManager:getTopmostVisibleWidget() == passage)
    passage:handleEvent(Event:new("Back"))
    assert(UIManager:getTopmostVisibleWidget() == card)
    assert(reader:handleEvent(Event:new("OpenVocabularyCard", "Reader", popup)))
    local reopened_card = UIManager:getTopmostVisibleWidget()
    assert(reopened_card ~= card and reopened_card.title == "Reader"
        and not UIManager:isWidgetShown(card),
        "Opening the card again left the previous card on screen")

    viewerAction(reopened_card, "Edit definition").callback()
    local editor
    for widget in UIManager:topdown_widgets_iter() do
        if widget.title == "Definition" and widget.getInputText then
            editor = widget
            break
        end
    end
    assert(editor and editor:isKeyboardVisible() and editor:getInputText() == "Replacement")
    local save = editor.button_table:getButtonById("save_definition")
    assert(save.frame.background == Blitbuffer.COLOR_WHITE and save.text_font_bold
        and (not save.label_widget.bgcolor or save.label_widget.bgcolor == save.frame.background),
        "Save definition must be bold with a uniform white background")
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-definition-editor.png")
    editor:setInputText("Unsaved definition")
    UIManager:close(reopened_card)
    assert(not UIManager:isWidgetShown(editor) and not editor:isKeyboardVisible()
        and vocabularyRow("Reader")[3] == "Replacement", "Closing a card left its editor, keyboard, or draft")

    assert(reader:handleEvent(Event:new("OpenVocabularyCard", "Reader", popup)))
    reopened_card = UIManager:getTopmostVisibleWidget()
    deleteCard(reopened_card)
    local confirmation = UIManager:getTopmostVisibleWidget()
    assert(confirmation.text == "Delete this Vocabulary card?")
    UIManager:close(reopened_card)
    assert(not UIManager:isWidgetShown(confirmation) and vocabularyRow("Reader"),
        "Closing a card left its confirmation or deleted the card")
    assert(UIManager:getTopmostVisibleWidget() == popup)
    local db_path = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"
    local db = SQ3.open(db_path)
    db:exec("UPDATE vocabulary SET due_time=0 WHERE word='Reader'")
    db:close()
    assert(reader:handleEvent(Event:new("ShowVocabBuilder")))
    local contextless_review = UIManager:getTopmostVisibleWidget()
    widgetAction(contextless_review, "Start review").callback()
    assert(reviewState(contextless_review).item.word == "Reader"
        and not contextless_review.review_quote_widget and #contextless_review.layout == 1,
        "Review should show only the word and Show answer when there is no quote")
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-review-no-context-front.png")
    widgetAction(contextless_review, "Show answer").callback()
    assert(not contextless_review.review_quote_widget and #contextless_review.layout == 1
        and contextless_review.review_answer_widget.text_widget.definition_source.text == dictionary_source_caption
        and reviewState(contextless_review).item.note == "Replacement",
        "Revealing the answer must show the definition without a quote")
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-review-no-context-answer.png")
    contextless_review:onClose()
    assert(UIManager:getTopmostVisibleWidget() == popup)

    db = SQ3.open(db_path)
    local stmt = db:prepare("UPDATE vocabulary SET due_time=0, note=?, prev_context=?, next_context=? WHERE word='Reader'")
    local long_answer = ("Definition with extended notes.\n"):rep(60) .. "Definition end."
    local before = "Another Reader reads nearby. "
    local after = (" More context from the selected passage.\n"):rep(55) .. "Final line of the saved excerpt."
    stmt:bind(long_answer, before, after):step()
    stmt:close()
    db:close()
    if not baseline then
        UIManager:forceRePaint()
        openDictionaryCard(popup)
        local long_dictionary_card = UIManager:getTopmostVisibleWidget()
        assert(long_dictionary_card.title == "Reader", "View card did not open the long saved definition")
        UIManager:forceRePaint()
        checkDictionaryCardFrame(long_dictionary_card)
        assert(long_dictionary_card.frame.dimen == dictionary_card_frame,
            "The definition and quote length changed the Dictionary preview frame")
        checkLongCard(long_dictionary_card, long_answer, before .. "【Reader】" .. after,
            output .. "/vocabulary-dictionary-card-long")
        long_dictionary_card:onClose()
        assert(UIManager:getTopmostVisibleWidget() == popup, "Closing the long card did not return to Dictionary")
    end

    local words, long_word = checkSearch(reader, output)
    local grade = checkReviewScroll(session, words, updated, long_answer, before, after, gap)
    checkReviewGrade(words, output, db_path, updated, grade, long_word)
    checkNestedLookup(session, notes, updated, db_path, original)
end
