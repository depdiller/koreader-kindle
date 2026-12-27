local DictQuickLookup = require("ui/widget/dictquicklookup")
local Translator = require("ui/translator")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")

local fixture = ...
local answer = fixture.answer
local click = fixture.click
local clickLabel = fixture.clickLabel
local gesture = fixture.gesture
local pendingPageRequest = fixture.pendingPageRequest
local replaceDuring = fixture.replaceDuring
local tap = fixture.tap
local top = fixture.top

local function translation()
    replaceDuring(Trapper, "dismissableRunInSubprocess", function()
        return true, { { { "Le phare indique l'entrée du port.", answer } }, nil, "fr" }
    end, function() Translator:_showTranslation(answer, true, "fr", "en") end)
    local result = top()
    assert(result.context.original == answer)
    result:showOriginal()
    local original = assert(result.child)
    UIManager:forceRePaint()
    original:onShowMenu()
    local menu = assert(original.text_menu)
    -- Add a second real child to the same owner to exercise sibling ordering.
    click(original, "find")
    local find
    for widget in UIManager:topdown_widgets_iter() do
        if widget.getInputText then find = widget; break end
    end
    assert(find, "Original text did not open Find")
    assert(menu ~= find and menu._kindle_dialog_owner == original and find._kindle_dialog_owner == original)
    return result, { [result] = "translation", [original] = "original", [find] = "find", [menu] = "menu" }
end

local function dictionary(reader, point)
    reader.highlight:onHold(nil, { pos = point })
    local selection = assert(reader.highlight.selected_text)
    assert(selection.text == "Reader", selection.text)
    local dictionary = reader.dictionary
    replaceDuring(dictionary, "stardictLookup", function(self, word, _, _, boxes, link, close, context)
        self:showDict(word, { { dict = "Fixture", word = word, definition = answer } }, boxes, link, close, context)
    end, function() dictionary:onLookupWord("Reader", true, nil, reader.highlight) end)
    local result = assert(dictionary.dict_window)
    assert(result._book_selection == selection)
    if not result._vocabulary_saved then click(result, "vocabulary") end
    assert(result._vocabulary_saved, "Dictionary did not save the selected word")
    local source, card
    if result.openVocabularyCards then
        -- Add stays a write action. The badge opens the saved cards for this word.
        UIManager:forceRePaint()
        tap{ dimen = assert(result._vocabulary_status_hit) }
        local count = assert(result._vocabulary_card_count)
        for index = 1, count do
            card = top()
            assert(card.title == "Reader" and card._kindle_dialog_owner == result and result._vocab_card == card)
            assert(card.navigation.count == count and card.navigation.index == index)
            if card.item.note == answer and card.item.definition_kind == "dictionary" then break end
            assert(index < count, "Saved dictionary definition missing from Reader cards")
            tap(assert(card.next_card))
            assert(not UIManager:isWidgetShown(card), "Previous card remained on the stack")
        end
        local action = assert(card.source_action, "Saved card has no passage")
        assert(action.action_label == "View in book")
        action.callback()
    else
        -- The historical single-card UI opens an intermediate source dialog.
        assert(result.button_table:getButtonById("vocabulary").text == "View card")
        click(result, "vocabulary")
        card = top()
        assert(card.title == "Reader" and card._kindle_dialog_owner == result)
        clickLabel(card, "Source details")
        source = top()
        assert(source.title == "Source details")
        clickLabel(source, "View in book")
        assert(not UIManager:isWidgetShown(source))
    end
    local passage = assert(card._book_passage)
    assert(top() == passage and passage._kindle_dialog_owner == card and pendingPageRequest(passage))
    local function inspect()
        return #DictQuickLookup.window_list, dictionary.dict_window == nil, card._book_passage == nil,
            not pendingPageRequest(passage) and not passage.page_timeout, passage.image == nil
    end
    return result, { [result] = "dictionary", [card] = "card", [passage] = "passage" }, inspect
end

local function assistant(reader)
    local Viewer = require("koassistant_chatgptviewer")
    local result = Viewer:new{
        title = "Explain", text = answer, render_markdown = false,
        original_highlighted_text = "the lighthouse",
        _ui = reader, _plugin = reader.koassistant, configuration = { features = {} },
    }
    UIManager:show(result)
    UIManager:forceRePaint()
    local inner = result.scroll_text_w.text_widget
    gesture(inner, "hold", 6)
    gesture(inner, "hold_release", 6)
    UIManager:forceRePaint()
    local popup = assert(result._text_selection_popup)
    assert(inner.highlight_rects and top() == popup and popup:getButtonById("save_definition"))
    local function inspect()
        return result._text_selection_popup == nil, _G.ActiveChatViewer == nil
    end
    return result, { [result] = "assistant", [popup] = "selection" }, inspect
end

return translation, dictionary, assistant
