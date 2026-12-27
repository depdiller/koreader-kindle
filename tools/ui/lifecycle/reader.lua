local DictQuickLookup = require("ui/widget/dictquicklookup")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local time = require("ui/time")
local UIManager = require("ui/uimanager")

local fixture = ...
local answer = fixture.answer
local checkClosed = fixture.checkClosed
local click = fixture.click
local findEditor = fixture.findEditor
local highlight = fixture.highlight
local openBookNote = fixture.openBookNote
local openTranslation = fixture.openTranslation
local reader = fixture.reader
local remember = fixture.remember
local selectText = fixture.selectText
local session = fixture.session
local top = fixture.top

local word_saved = false

local function bookNoteCycle()
    local note = openBookNote()
    local branch = (session.round - 1) % 5
    if branch == 0 then
        click(note.button_table, "edit_book_note")
    else
        note:onShowMenu()
        click(remember(top()).buttontable, "highlight_menu")
        local toolbar = remember(assert(note._highlight_menu))
        local button = ({ 2, 3, 4, 6 })[branch]
        toolbar.buttontable.buttons_layout[1][button].callback()
        checkClosed(toolbar, "Highlight toolbar")
    end
    local child = remember(findEditor() or top())
    assert(child ~= note and child ~= reader, "Highlight or note action opened no window")
    UIManager:forceRePaint()
    -- On alternate rounds, use the normal Back path and check that it returns to the same note.
    if session.round % 2 == 0 then
        if child.getInputText then child:onCloseDialog() else child:onClose() end
        assert(top() == note, "Closing the child did not restore the same Book note")
    end
    note:onClose()
    checkClosed(child, "Book-note action")
    assert(top() == reader and not highlight.highlight_dialog, "Book note left a dialog or keyboard open")
end

local function translationCycle()
    local view = openTranslation()
    local child, nested
    if session.round % 2 == 0 then
        view:showOriginal()
        child = remember(assert(view.child))
        UIManager:forceRePaint()
        if session.round % 4 == 0 then
            click(child.button_table, "find")
        else
            child:onShowMenu()
        end
        nested = remember(top())
        assert(nested ~= child, "The original viewer did not open a child")
    else
        view:addBookNote("Temporary edit")
        child = remember(assert(findEditor()))
        assert(child.getInputText, "Translate did not open the note editor")
    end
    UIManager:forceRePaint()
    view:onClose()
    checkClosed(child, "Translate child")
    if nested then checkClosed(nested, "Original-viewer child") end
    assert(top() == reader, "Translate left a dialog or keyboard open")
end

local function dictionaryCycle()
    reader.dictionary:showDict("Reader", {
        { dict = "Fixture", word = "Reader", definition = "One who reads." },
    }, nil, nil, nil, { entry = session.vocabulary_entry })
    local dictionary = remember(top())
    assert(dictionary.lookupword == "Reader")
    if not word_saved then
        click(dictionary.button_table, "vocabulary")
        word_saved = true
    end
    if dictionary.openVocabularyCards then
        UIManager:forceRePaint()
        local badge = assert(dictionary._vocabulary_status_hit)
        local point = Geom:new{ x = badge.x + math.floor(badge.w / 2), y = badge.y + math.floor(badge.h / 2) }
        UIManager:sendEvent(Event:new("Gesture", { ges = "tap", pos = point, time = time.now() }))
    else
        click(dictionary.button_table, "vocabulary")
    end
    local card = remember(top())
    assert(card ~= dictionary and card.title == "Reader")
    UIManager:forceRePaint()
    if session.round % 2 == 0 then UIManager:close(dictionary) else dictionary:onClose() end
    checkClosed(card, "Vocabulary card")
    assert(top() == reader and #DictQuickLookup.window_list == 0 and not reader.dictionary.dict_window,
        "Dictionary retained the closed article")
end

local function resultSelectionCycle()
    reader.dictionary:showDict("Reader", {
        { dict = "Fixture", word = "Reader", definition = answer },
    })
    local dictionary = remember(top())
    UIManager:forceRePaint()
    local inner = dictionary.stw_widget.text_widget
    selectText(inner, session.round % 2 == 0 and 64 or nil)
    local menu = remember(assert(dictionary._definition_popup))
    assert(menu:getButtonById("save_definition"))
    menu:onClose()
    assert(not dictionary._definition_popup and inner.highlight_clear_and_redraw_action and top() == dictionary,
        "Dictionary did not schedule clearing the selection after closing its menu")
    dictionary:onClose()
    checkClosed(menu, "Dictionary selection menu")
    assert(not inner.highlight_clear_and_redraw_action,
        "Closing Dictionary left a delayed redraw of its definition")

    local Viewer = require("koassistant_chatgptviewer")
    local viewer = remember(Viewer:new{
        title = "Explain", text = answer, render_markdown = false,
        original_highlighted_text = "the lighthouse",
        _ui = reader, _plugin = reader.koassistant,
        configuration = { features = {} },
    })
    UIManager:show(viewer)
    UIManager:forceRePaint()
    inner = viewer.scroll_text_w.text_widget
    selectText(inner, session.round % 2 == 0 and 64 or nil)
    menu = remember(assert(viewer._text_selection_popup))
    assert(menu:getButtonById("save_definition"))
    if session.round % 2 == 1 then
        menu:onClose()
        assert(not viewer._text_selection_popup and not inner.highlight_rects and top() == viewer,
            "KOAssistant kept the selected text after closing its menu")
    end
    UIManager:close(viewer)
    checkClosed(menu, "KOAssistant selection menu")
    assert(not viewer._text_selection_popup and top() == reader,
        "KOAssistant retained the menu after closing its answer")
end

return bookNoteCycle, translationCycle, dictionaryCycle, resultSelectionCycle
