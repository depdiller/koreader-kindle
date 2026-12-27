local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local notes = require("vocab_notes")

local controls, capture, layout, edit = ...
local await = controls.await
local exec = controls.exec
local gesture = controls.gesture
local notice = controls.notice
local override = controls.override
local reject = controls.reject
local tap = controls.tap
local top = controls.top
local buttons = layout.buttons

local function compare(probe, label, failure, button)
    local owner = top()
    override(notes, "getCards", function() return nil, "injected read failure" end, function() tap(button) end)
    notice(probe, capture, label .. "-read", label == "dictionary-full" and failure or "Unable to read Vocabulary.")
    assert(top() == owner)
    override(package.loaded, "vocab_compare", function() return false end, function() tap(button) end)
    notice(probe, capture, label .. "-open", "Unable to open the saved cards for Reader.")
    assert(top() == owner)
    tap(button)
    local dialog = top()
    local add = assert(dialog.button_table:getButtonById("add_new_card"))
    local replace = assert(dialog.button_table:getButtonById("replace_card"))
    assert(add.enabled and replace.enabled)
    probe(capture, label .. "-compare", buttons(add, replace))
    for _, operation in ipairs({{"INSERT", add}, {"UPDATE", replace}}) do
        reject("BEFORE " .. operation[1] .. " ON vocabulary")
        tap(operation[2])
        exec("DROP TRIGGER reject")
        assert(UIManager:isWidgetShown(dialog) and #notes.getCards("Reader") == 1)
        notice(probe, capture, label .. "-" .. operation[1]:lower(), failure)
    end
    local old = dialog.item.note
    assert(old == "Original definition")
    exec("UPDATE vocabulary SET note='Concurrent edit'")
    tap(replace)
    assert(not UIManager:isWidgetShown(dialog) and notes.getCards("Reader")[1].note == "Concurrent edit")
    notice(probe, capture, label .. "-conflict", "This Vocabulary card changed. Reopen it before editing.")
    exec("UPDATE vocabulary SET note='" .. old:gsub("'", "''") .. "'")
end

local function selectText(text)
    UIManager:forceRePaint()
    local x, y = text:_getXYForCharPos(3)
    local p = Geom:new{ x = text.dimen.x + x + 1, y = text.dimen.y + y + 3 }
    gesture("hold", p)
    gesture("hold_release", p)
end

return function(reader, point, probe)
    reader.doc_props.title, reader.doc_props.authors = "Vocabulary Test Book", "Test Author"
    gesture("hold", point)
    local selection = assert(reader.highlight.selected_text)
    assert(selection.text == "Reader", selection.text)
    local entry = notes.capture("Reader", "Original definition", reader, selection)
    entry.prev_context, entry.next_context = "Before ", " after"
    assert(entry.source and notes.saveDefinition(entry))
    gesture("hold_release", point)
    local dialog = assert(reader.highlight.highlight_dialog)
    local dictionary
    for i, row in ipairs(dialog.buttons) do
        for j, button in ipairs(row) do
            if button.icon == "hl.dict" then dictionary = dialog.buttontable.buttons_layout[i][j] end
        end
    end
    tap(assert(dictionary))
    await(function()
        local popup = reader.dictionary.dict_window
        return popup and UIManager:isWidgetShown(popup)
    end, "Dictionary")
    local popup = reader.dictionary.dict_window
    popup:openVocabularyCards()
    edit(probe, popup, "dictionary")
    override(popup.results[popup.dict_index], "definition", "", function()
        tap(popup.button_table:getButtonById("vocabulary"))
    end)
    notice(probe, capture, "empty-article", "No dictionary definition to save.")
    local save = require("vocab_selection")
    save("Reader", "", reader, selection, {owner = popup})
    notice(probe, capture, "blank-selection", "Select a word and its definition first.")
    save("Reader", "Definition", reader, nil, {owner = popup, entry = {word = "Reader"}})
    notice(probe, capture, "missing-selection", "Select text in a book to save its source.")
    override(notes, "capture", function() error("injected capture failure") end, function()
        save("Reader", "Definition", reader, selection, {owner = popup})
    end)
    notice(probe, capture, "source-read-error", "Unable to read the definition source.")
    override(package.loaded, "vocab_notes", nil, function()
        save("Reader", "Definition", reader, selection, {owner = popup})
    end)
    notice(probe, capture, "storage-unavailable", "Vocabulary is unavailable.")
    compare(probe, "dictionary-full", "Unable to add to Vocabulary.", popup.button_table:getButtonById("vocabulary"))
    selectText(popup.stw_widget.text_widget)
    compare(probe, "dictionary-selected", "Unable to save the definition.", top():getButtonById("save_definition"))
    popup:onClose()

    local Viewer = require("koassistant_chatgptviewer")
    local history = require("koassistant_message_history"):new()
    history:addAssistantMessage("An offline answer.")
    local viewer = Viewer:new{
        original_history = history, _vocabulary_entry = entry,
        title = "Quick Define", text = "An offline answer.",
        original_highlighted_text = "AI fixture", _ui = reader,
        configuration = { features = { dictionary_view = true, minimal_buttons = true, vocab_word_auto_added = true } },
    }
    UIManager:show(viewer)
    viewer:openVocabularyCards()
    edit(probe, viewer, "assistant")
    compare(probe, "assistant-full", "Unable to save the definition.", viewer.button_table:getButtonById("vocab_add"))
    Viewer.buildTextSelectionPopup("Offline selected AI definition", {
        owner = viewer, ui = reader, vocabulary_entry = entry, original_highlighted_text = "AI fixture",
    })
    compare(probe, "assistant-selected", "Unable to save the definition.", top():getButtonById("save_definition"))
    viewer:onClose()

    gesture("hold", point)
    gesture("hold_release", point)
    local translator = require("ui/translator")
    override(require("ui/trapper"), "dismissableRunInSubprocess", function()
        return true, { { { "Fixture means example.", "Reader" } }, nil, "en" }
    end, function() translator:_showTranslation("Reader", true, "en", "en", true) end)
    local translation = top()
    translation:onShowMenu()
    tap(top():getButtonById("view_card"))
    edit(probe, translation, "translation")
    selectText(translation.scroll_text_w.text_widget)
    assert(translation.selected_translation == "Fixture")
    compare(probe, "translation-selected", "Unable to save the definition.", translation.button_table:getButtonById("save_definition"))
    translation:onClose()
end
