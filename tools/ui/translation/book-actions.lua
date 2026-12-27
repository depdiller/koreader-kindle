local Blitbuffer = require("ffi/blitbuffer")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local time = require("ui/time")
local UIManager = require("ui/uimanager")

return function(session)
    local reader, highlight, translation = session.reader, session.highlight, session.translation
    local open, checkDock, stage, openMenu = session.open, session.checkDock, session.stage, session.openMenu
    local selectWord, findButton = session.selectWord, session.findButton

    local viewer = open("Reader")
    assert(viewer.context.selection == highlight.selected_text)
    assert(viewer.original_preview[1][4] == nil, "Short original displays an unnecessary full-view command")
    checkDock(viewer)
    stage("translation-with-note")
    local note = assert(openMenu(viewer):getButtonById("book_note"), "Verified source cannot be added to a book note")
    note.callback()
    local editor
    for widget in UIManager:topdown_widgets_iter() do
        if widget._input_widget then editor = widget; break end
    end
    assert(editor and editor:getInputText() == translation, "Book note did not receive the exact translation")
    assert(#reader.annotation.annotations == 1 and reader.annotation.annotations[1].text:find("Reader", 1, true),
        "Book note is missing its source range")
    assert(editor.button_table:getButtonById("close")).callback()
    assert(#reader.annotation.annotations == 0, "Closing the editor left a temporary note")
    viewer:onClose()

    viewer = open("Reader")
    selectWord(viewer)
    checkDock(viewer)
    stage("translation-selection-definition")
    local table_widget = viewer.button_table
    for row_index, buttons in ipairs(table_widget.buttons_layout) do
        local row = table_widget.container[3 + 4 * (row_index - 1)]
        assert(#buttons > 1 and #row == 2 * #buttons - 1, "Missing Translator selection action row")
        for i = 2, #row, 2 do
            assert(row[i].background == Blitbuffer.COLOR_GRAY and row[i].dimen.w == table_widget.sep_width,
                "Translator selection actions need visible dividers")
        end
    end
    local dictionary = reader.dictionary
    local native_lookup = rawget(dictionary, "onLookupWord")
    local lookup_word, lookup_context
    dictionary.onLookupWord = function(_, word, _, _, _, _, _, context)
        lookup_word, lookup_context = word, context
        return true
    end
    local lookup = assert(viewer.button_table:getButtonById("lookup_selection"))
    local ok, err = pcall(lookup.callback)
    dictionary.onLookupWord = native_lookup
    assert(ok, err)
    assert(lookup_word == "Fixture" and lookup_context and lookup_context.parent == viewer
        and lookup_context.entry.word == "Reader"
        and require("vocab_notes").resolveSource(lookup_context.entry, reader) == viewer.context.selection.pos0,
        "Translate did not pass the source word and selection to Dictionary")
    selectWord(viewer)
    local save = assert(viewer.button_table:getButtonById("save_definition"))
    local cancel = assert(viewer.button_table:getButtonById("cancel_selection"))
    local save_label, cancel_label = save.label_widget, cancel.label_widget
    assert(save_label.face.size == cancel_label.face.size and save_label.bold and not cancel_label.bold
        and not save.did_truncation_tweaks and not cancel.did_truncation_tweaks, "Translator selection toolbar typography")
    save.callback()
    assert(not viewer.selected_translation and require("vocab_notes").getDefinition("Reader") == "Fixture")
    local saved_notification = UIManager:getTopmostVisibleWidget()
    if saved_notification ~= viewer then UIManager:close(saved_notification) end
    UIManager:forceRePaint()
    checkDock(viewer)
    stage("translation-saved")
    local function viewCard()
        local menu = openMenu(viewer)
        stage("translation-saved-menu")
        assert(menu:getButtonById("view_card"), "Translate has no View card after saving").callback()
    end
    viewCard()
    local card = UIManager:getTopmostVisibleWidget()
    assert(card ~= viewer and card._kindle_dialog_owner == viewer)
    assert(card.item.definition_kind == "translate"
        and card.scroll_text_w.text_widget.definition_source.text == "Definition source: Translate")
    stage("translation-card")
    local outer, inner = viewer.frame.dimen, card.frame.dimen
    local inset = Size.padding.large
    assert(inner.x >= outer.x + inset and inner.x + inner.w <= outer.x + outer.w - inset
        and inner.y >= outer.y + inset and inner.y + inner.h <= outer.y + outer.h - inset,
        "The card and translation frames touch")
    local reader_position = reader.rolling.xpointer
    local quote = assert(card.source_quote)[1].dimen
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = time.now(), pos = Geom:new{
        x = quote.x + math.floor(quote.w / 2), y = quote.y + math.floor(quote.h / 2),
    } }))
    local passage = assert(card._book_passage)
    assert(UIManager:getTopmostVisibleWidget() == passage and UIManager:isWidgetShown(viewer))
    UIManager:forceRePaint()
    local close_page = passage.close_button.dimen
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = time.now(), pos = Geom:new{
        x = close_page.x + math.floor(close_page.w / 2), y = close_page.y + math.floor(close_page.h / 2),
    } }))
    assert(UIManager:getTopmostVisibleWidget() == card and not UIManager:isWidgetShown(passage)
        and reader.rolling.xpointer == reader_position,
        "Closing the passage did not return to the same Translate card")
    local close = card.titlebar.right_button.dimen
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = time.now(), pos = Geom:new{
        x = close.x + math.floor(close.w / 2), y = close.y + math.floor(close.h / 2),
    } }))
    assert(UIManager:getTopmostVisibleWidget() == viewer, "Closing View card did not return to Translate")
    viewCard()
    UIManager:getTopmostVisibleWidget():handleEvent(Event:new("Close"))
    assert(UIManager:getTopmostVisibleWidget() == viewer, "Back from View card did not return to Translate")
    assert(#reader.annotation.annotations == 0, "Saving a definition created a book note")
    viewCard()
    card = UIManager:getTopmostVisibleWidget()
    card:onShowMenu()
    local menu = UIManager:getTopmostVisibleWidget()
    assert(findButton(menu.buttontable, "Delete")).callback()
    local confirmation = UIManager:getTopmostVisibleWidget()
    assert(confirmation.text == "Delete this Vocabulary card?")
    confirmation.ok_callback()
    assert(UIManager:getTopmostVisibleWidget() == viewer and not require("vocab_notes").hasWord("Reader"))
    local after_delete = openMenu(viewer)
    assert(not after_delete:getButtonById("view_card"), "Translate kept View card after deletion")
    assert(after_delete:onClose())
    viewer:onClose()
    assert(not highlight.highlight_dialog and not highlight.selected_text)
end
