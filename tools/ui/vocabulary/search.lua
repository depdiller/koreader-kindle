local Blitbuffer = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local Device = require("device")
local Event = require("ui/event")
local Size = require("ui/size")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")

local fixture, checkVocabularyBackdrop = ...
local baseline = fixture.baseline
local tap = fixture.controls.tap
local tapCenter = fixture.controls.tapCenter
local vocabularyInputDialog = fixture.controls.vocabularyInputDialog
local widgetAction = fixture.controls.widgetAction
local checkFilterRecovery = fixture.filterRecovery.checkFilterRecovery
local failWordsRead = fixture.filterRecovery.failWordsRead
local dismissNotification = fixture.lookup.dismissNotification

return function(reader, output)
    assert(reader:handleEvent(Event:new("ShowVocabBuilder")))
    local words = UIManager:getTopmostVisibleWidget()
    assert(words._view_mode == "list" and words._list_items[1].word == "Reader")
    UIManager:forceRePaint()
    checkVocabularyBackdrop(words, output)
    widgetAction(words, "Search words")
    local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    local stmt = db:prepare([[
                INSERT INTO vocabulary (word, title_id, create_time, due_time, note, source)
                SELECT ?, title_id, create_time, ?, note, source FROM vocabulary WHERE word = 'Reader'
            ]])
    stmt:bind("Postponed Review fixture", 1):step()
    stmt:clearbind():reset()
    stmt:bind("Next Review fixture", 2):step()
    stmt:close()
    db:exec("UPDATE vocabulary SET prev_context='', next_context=char(32, 9, 10) WHERE word='Next Review fixture'")
    local long_word = ("Сверхдлинноеслово"):rep(15)
    stmt = db:prepare([[
                INSERT INTO vocabulary (word, title_id, create_time, due_time, note, source)
                SELECT ?, title_id, create_time + 2, ?, note, source FROM vocabulary WHERE word = 'Reader'
            ]])
    stmt:bind(long_word, os.time() + 7200):step()
    stmt:close()
    db:close()
    words:reloadItems()
    widgetAction(words, "Search words").callback()
    local search = vocabularyInputDialog("Search words")
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-search-editor.png")
    tapCenter(assert(search.button_table:getButtonById("close")).dimen)
    assert(not UIManager:isWidgetShown(search))
    widgetAction(words, "Search words").callback()
    search = vocabularyInputDialog("Search words")
    search:setInputText(long_word)
    failWordsRead(search.buttons[1][2].callback)
    dismissNotification("Couldn’t load your cards")
    assert(UIManager:isWidgetShown(search) and search:isKeyboardVisible() and search:getInputText() == long_word
        and words._search_query == nil and #words._list_items == 4,
        "A failed search lost the draft, keyboard or active Words list")
    search.buttons[1][2].callback()
    assert(#words._list_items == 1 and words._list_items[1].word == long_word,
        "Words did not keep or match the complete Cyrillic search")
    UIManager:forceRePaint()
    local word_row = words.main_content[2][1][1][1].dimen
    tap(word_row.x + words.item_width - Size.padding.default - 1, word_row.y + math.floor(word_row.h / 2))
    local long_card = UIManager:getTopmostVisibleWidget()
    assert(long_card.title == (baseline and "Word details" or "Details"),
        "Missing long headword card, got " .. tostring(long_card.title))
    assert(long_card.text:find(long_word, 1, true), "Card hid the full headword")
    assert(long_card.schedule_widget.text:find("^Due in "), "Card hid the future review time")
    UIManager:forceRePaint()
    local dock = long_card.button_table.dimen
    local schedule = long_card.schedule_widget
    assert(schedule.dimen.y + schedule.dimen.h < dock.y and schedule.alignment == "right",
        "Review time should sit on the right, above the edit button")
    Device.screen:shot(output .. "/vocabulary-long-headword-card.png")
    long_card:onClose()
    local search_action = widgetAction(words, "Search active")
    assert(search_action.frame.background == Blitbuffer.COLOR_WHITE and search_action.text_font_bold,
        "Active search must be marked by its label and weight")
    assert(not search_action.did_truncation_tweaks, "Search reduced its action font for a long query")
    Device.screen:shot(output .. "/vocabulary-long-search.png")
    search_action.callback()
    search = vocabularyInputDialog("Search words")
    assert(search:getInputText() == long_word, "Search did not restore its full query")
    search:setInputText("Unapplied search draft")
    UIManager:forceRePaint()
    tap(0, 0)
    assert(UIManager:isWidgetShown(search) and not search:isKeyboardVisible(), "First outside tap did not dismiss only the keyboard")
    tap(0, 0)
    assert(not UIManager:isWidgetShown(search) and words._search_query == long_word and #words._list_items == 1,
        "Cancel did not restore the applied search")
    search_action.callback()
    search = vocabularyInputDialog("Search words")
    search:setInputText(long_word .. "!")
    search.buttons[1][2].callback()
    local feedback = UIManager:getTopmostVisibleWidget()
    assert(feedback.title == "No matching words" and words._search_query == long_word and #words._list_items == 1,
        "An unsuccessful search replaced the previous results")
    UIManager:forceRePaint()
    assert(feedback:getContentSize().h < Device.screen:getHeight() / 2)
    tap(0, 0)
    assert(not UIManager:isWidgetShown(feedback) and UIManager:getTopmostVisibleWidget() == words
        and words._search_query == long_word, "Outside tap lost the prior Words search")
    local search_again = widgetAction(words, "Search active")
    search_again.callback()
    search = vocabularyInputDialog("Search words")
    search:setInputText(long_word .. "!")
    search.buttons[1][2].callback()
    feedback = UIManager:getTopmostVisibleWidget()
    feedback:getButtonById("edit_search").callback()
    search = vocabularyInputDialog("Search words")
    assert(search:getInputText() == long_word .. "!", "Edit search lost the full failed query")
    search:setInputText("pigeon")
    search.buttons[1][2].callback()
    feedback = UIManager:getTopmostVisibleWidget()
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-no-matches.png")
    local clear = feedback:getButtonById("clear_search")
    failWordsRead(function() tapCenter(clear.dimen) end)
    dismissNotification("Couldn’t load your cards")
    assert(UIManager:isWidgetShown(feedback) and words._search_query == long_word and #words._list_items == 1,
        "A failed Clear search dismissed the retry action or discarded results")
    tapCenter(clear.dimen)
    assert(#words._list_items == 4 and words._list_page == 1 and words._search_query == nil,
        "Clearing a failed search did not restore Words")
    checkFilterRecovery(words, output)
    return words, long_word
end
