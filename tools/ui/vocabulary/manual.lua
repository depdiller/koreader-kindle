local Device = require("device")
local Event = require("ui/event")
local DictQuickLookup = require("ui/widget/dictquicklookup")
local UIManager = require("ui/uimanager")

local fixture, checkDictionaryXrayRelease,
    checkVocabularyMenu, checkAiDictionary, checkConfiguredActions, checkPagination = ...
local baseline = fixture.baseline
local tapCenter = fixture.controls.tapCenter
local viewerAction = fixture.controls.viewerAction
local assertOnScreen = fixture.lookup.assertOnScreen
local openDictionaryCard = fixture.lookup.openDictionaryCard
local selectDefinition = fixture.lookup.selectDefinition
local waitForLookup = fixture.lookup.waitForLookup
local checkSecondBookTitle = fixture.secondBook.checkSecondBookTitle
local vocabularyRow = fixture.state.vocabularyRow
local checkDictionaryToolbar = fixture.toolbar.checkDictionaryToolbar

return function(session, original_selection, mode, exact_boundary)
    local reader, popup = session.reader, session.popup
    local output, finish = session.output, session.finish
    local button, ai = session.button, session.ai
    local vocab_width, ai_x = session.vocab_width, session.ai_x

    button.callback()
    local row = assert(vocabularyRow("Reader"), "Manual dictionary action did not save")
    assert(row[2] == "Test book - Test author", "Dictionary action lost the book title or author")
    if fixture.single_card then
        -- The old schema cannot stage the multi-card review fixtures. Open its
        -- saved row directly and drive the same pagination and gesture probes.
        assert(exact_boundary and button.text == "View card" and popup._vocabulary_saved)
        assert(row[3] == "A person who reads.")
        popup:onClose()
        reader:handleEvent(Event:new("ShowVocabBuilder"))
        local widget = UIManager:getTopmostVisibleWidget()
        assert(widget._view_mode == "list" and #widget._list_items == 1)
        local function footer()
            UIManager:forceRePaint()
            if widget._list_pages == 1 then return widget.layout[#widget.layout] end
            return widget.main_content[#widget.main_content - 1][1]
        end
        local path = require("datastorage"):getSettingsDir() .. "/vocabulary_builder.sqlite3"
        local minimum = math.ceil(9.6 * (Device.display_dpi or Device.screen:getDPI()) / 25.4)
        checkPagination(widget, output, path, minimum, footer, footer(), exact_boundary)
        return finish(true)
    end
    assert(button.text == "Add to Vocabulary" and popup._vocabulary_saved, "Saved word is missing its confirmation")
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/dictionary-saved.png")
    checkDictionaryToolbar(popup, output, "saved", true)
    assert(button.dimen.w == vocab_width and ai.dimen.x == ai_x, "Saving moved the Dictionary actions")
    if not baseline then
        local refresh = dofile(os.getenv("KINDLE_QUOTE_SCROLL_SCENARIO"))
        refresh.checkWindow(function() openDictionaryCard(popup) end, popup, output .. "/dictionary-card-refresh")
    end
    openDictionaryCard(popup)
    local card = UIManager:getTopmostVisibleWidget()
    assert(card.title == "Reader" and vocabularyRow("Reader"), "View card should open the saved word")
    UIManager:forceRePaint()
    tapCenter(card.titlebar.right_button.dimen)
    assert(UIManager:getTopmostVisibleWidget() == popup, "Closing View card did not return to Dictionary")
    openDictionaryCard(popup)
    card = UIManager:getTopmostVisibleWidget()
    card:handleEvent(Event:new("Close"))
    assert(UIManager:getTopmostVisibleWidget() == popup, "Back from View card did not return to Dictionary")
    openDictionaryCard(popup)
    card = UIManager:getTopmostVisibleWidget()
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/dictionary-card.png")
    card:onShowMenu()
    UIManager:forceRePaint()
    local card_menu = UIManager:getTopmostVisibleWidget()
    local area = card_menu:getContentSize()
    local glyph = card.titlebar.left_button.image.dimen
    Device.screen:shot(output .. "/dictionary-card-menu.png")
    assert(row[3] == "A person who reads.", "Add to Vocabulary lost the current Dictionary definition")
    assertOnScreen(area)
    if glyph.y + glyph.h + area.h <= Device.screen:getHeight() then
        assert(area.y == glyph.y + glyph.h, "Card format menu should open below its icon")
    elseif glyph.y >= area.h then
        assert(area.y + area.h == glyph.y, "Card format menu should attach above its icon")
    end
    viewerAction(card_menu, "Delete").callback()
    local confirmation = UIManager:getTopmostVisibleWidget()
    assert(confirmation.text == "Delete this Vocabulary card?")
    confirmation.ok_callback()
    assert(not UIManager:isWidgetShown(confirmation) and not UIManager:isWidgetShown(card),
        "Deleting the card left its confirmation open")
    assert(UIManager:getTopmostVisibleWidget() == popup, "Deleting the card did not return to Dictionary")
    assert(not vocabularyRow("Reader") and button.text == "Add to Vocabulary" and not popup._vocabulary_saved,
        "Dictionary retained the View card action after deleting that card")
    button.callback()
    assert(vocabularyRow("Reader"))
    local menu = selectDefinition(popup)
    local clear = popup.clearDictionaryHighlight
    local cleared = 0
    popup.clearDictionaryHighlight = function(self)
        cleared = cleared + 1
        return clear(self)
    end
    UIManager:close(menu)
    assert(cleared == 1 and UIManager:isWidgetShown(popup) and not popup._definition_popup,
        "Closing the definition menu directly retained the selection")
    cleared = 0
    menu = selectDefinition(popup)
    menu:getButtonById("lookup_selection").callback()
    waitForLookup(reader, popup, function(child)
        assert(child.lookupword == "person")
        assert(not vocabularyRow("person"), "Nested lookup added a word without a manual action")
        assert(child.button_table:getButtonById("vocabulary"), "Nested dictionary has no Vocabulary button")
        assert(UIManager:isWidgetShown(popup) and not UIManager:isWidgetShown(menu) and cleared == 0)
        child:onClose()
        assert(cleared == 1 and #DictQuickLookup.window_list == 1 and UIManager:isWidgetShown(popup))
        popup:onClose()
        assert(#DictQuickLookup.window_list == 0, "Closed dictionaries retained in window_list")
        checkDictionaryXrayRelease(reader, function()
            if mode == "manual-legacy" then
                checkVocabularyMenu(reader, output, exact_boundary)
                checkAiDictionary(reader, output, finish, original_selection, function()
                    checkConfiguredActions(reader, output, finish, original_selection)
                end)
            else
                checkSecondBookTitle(reader, finish, row[3], output)
            end
        end, finish)
    end, finish)
end
