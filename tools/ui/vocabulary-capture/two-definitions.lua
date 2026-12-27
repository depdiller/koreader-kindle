local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local SQ3 = require("lua-ljsqlite3/init")
local DataStorage = require("datastorage")

local session, testCrowdedHeader, reviewCards = ...
local assertCaption = session.cards.assertCaption
local openCard = session.cards.openCard
local turnCard = session.cards.turnCard
local endTest = session.endTest
local dismiss = session.gestures.dismiss
local gesture = session.gestures.gesture
local selectDefinition = session.gestures.selectDefinition
local shot = session.gestures.shot
local tap = session.gestures.tap
local top = session.gestures.top
local assertSameFrame = session.header.assertSameFrame
local registerCard = session.header.registerCard
local notes = session.notes
local output = session.output
local reader = session.reader
local acceptNewCard = session.save.acceptNewCard
local onlyCard = session.save.onlyCard
local openNewDefinition = session.save.openNewDefinition
local rejectWrite = session.save.rejectWrite
local screen = session.screen
local supportsMultipleCards = session.supportsMultipleCards

return function(popup, selected)
    shot(output, "run-dictionary")
    selectDefinition(popup, 3, 18):getButtonById("save_definition").callback()
    dismiss("Definition saved to Vocabulary.")
    local single_frame
    if supportsMultipleCards then
        local single = openCard(popup, "run-single-card")
        assert(single.navigation.count == 1 and not single.next_card and single.item.id == onlyCard("run").id)
        single_frame = single.frame.dimen:copy()
        single:onClose()
        assert(top() == popup)
    end
    if supportsMultipleCards then
        local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
        db:exec("UPDATE vocabulary SET due_time = 1, review_count = 8, streak_count = 5 WHERE word = 'run'")
        db:close()
    end
    local selection_menu = selectDefinition(popup, 23, 40)
    selection_menu:getButtonById("save_definition").callback()
    if not supportsMultipleCards then
        assert(top().title == "Compare definitions")
        shot(output, "run-second-save")
        endTest(true)
        return
    end
    local comparison = top()
    assert(comparison.comparison and comparison.navigation.count == 1)
    local comparison_width = comparison.width
    assert(comparison.text:find(comparison.item.note, 1, true)
        and comparison.new_definition_scroll.text:find(comparison.comparison.entry.note, 1, true))
    shot(output, "run-compare-one")
    registerCard(comparison, "run-compare-one")
    local comparison_frame = comparison.frame.dimen:copy()
    local saved_id = comparison.item.id
    local owner_frame = popup.dict_frame.dimen
    local expected_top = math.max(0, math.min(owner_frame.y + math.floor((owner_frame.h - comparison_frame.h) / 2),
        screen:getHeight() - comparison_frame.h))
    assert(comparison_frame.y == expected_top, "Comparison should center on the Dictionary")
    local original_note = comparison.item.note
    local proposed = comparison.comparison.entry.note
    local preview = openNewDefinition(comparison)
    assert(preview.title == "New definition" and preview.text == proposed)
    preview:onClose()
    assert(top() == comparison)
    comparison:onClose()
    assert(top() == selection_menu, "Cancel should return to the selected definition")
    assert(onlyCard("run").note == original_note, "Cancel wrote a card")
    selection_menu:getButtonById("save_definition").callback()
    acceptNewCard()
    dismiss("Definition saved to Vocabulary.")
    selection_menu = selectDefinition(popup, 23, 40)
    selection_menu:getButtonById("save_definition").callback()
    comparison = top()
    assert(comparison.comparison and comparison.navigation.count == 2)
    shot(output, "run-compare-two")
    registerCard(comparison, "run-compare-two")
    assertSameFrame(comparison, comparison_frame)
    if comparison.item.id ~= saved_id then comparison = turnCard(comparison, "next_card") end
    assert(comparison.item.id == saved_id, "Replace did not select the intended card")
    -- Use a different excerpt to verify the replacement and scheduled date by ID.
    comparison:onClose()
    UIManager:close(selection_menu)
    selectDefinition(popup, 3, 40):getButtonById("save_definition").callback()
    comparison = top()
    if comparison.item.id ~= saved_id then comparison = turnCard(comparison, "next_card") end
    local new_note = comparison.comparison.entry.note
    assert(new_note ~= original_note)
    local replace = assert(comparison.button_table:getButtonById("replace_card"))
    rejectWrite(comparison, "UPDATE", replace)
    local start = os.time()
    replace.callback()
    dismiss("Definition saved to Vocabulary.")
    local replaced = assert(notes.getCardById(saved_id))
    local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
    local row = db:prepare("SELECT review_time, review_count, streak_count FROM vocabulary WHERE id = ?")
    local reviewed = row:bind(saved_id):step()
    row:close()
    db:close()
    assert(replaced.note == new_note and notes.resolveSource(replaced, reader) == selected.pos0)
    assert(tonumber(reviewed[1]) >= start and replaced.due_time == tonumber(reviewed[1]) + 300
        and tonumber(reviewed[2]) == 0 and tonumber(reviewed[3]) == 0,
        "Replacing the definition should restart its review schedule")
    local cards = assert(notes.getCards("run"))
    assert(#cards == 2 and cards[1].id ~= cards[2].id and cards[1].note ~= cards[2].note)
    local neighbor = cards[cards[1].id == saved_id and 2 or 1]
    assert(neighbor.due_time == neighbor.create_time + 300, "Replacement changed the neighboring card")
    for _, card in ipairs(cards) do
        assert(card.note:find("Operate a business", 1, true) or card.note:find("Move quickly on foot", 1, true))
        assert(card.definition_kind == "dictionary" and card.definition_word == "run"
            and notes.resolveSource(card, reader) == selected.pos0)
    end
    popup.button_table:getButtonById("vocabulary").callback()
    comparison = top()
    assert(comparison.comparison and comparison.navigation.count == 2 and comparison._kindle_dialog_owner == popup)
    assert(comparison.width == comparison_width, "Saving the whole article and a fragment should use the same frame")
    comparison:onClose()
    assert(top() == popup)
    shot(output, "run-saved-count")
    local opened = openCard(popup, "run-opened-card")
    assert(opened._kindle_dialog_owner == popup and opened.scroll_text_w
        and opened.navigation.index == 1 and opened.navigation.count == 2)
    assert(not opened.previous_card.enabled and opened.next_card.enabled)
    assertCaption(opened, cards[1].note, "Definition source: Dictionary")
    assertSameFrame(opened, single_frame)
    local dictionary_card_id = opened.item.id
    assert(opened.titlebar.labels[3], "Short words should keep the review time in the header")
    local count = opened.titlebar.page_label.dimen
    tap(count)
    tap(opened.previous_card.image.dimen)
    assert(top() == opened, "The counter and disabled arrow must leave the current card open")
    local arrow, close = opened.next_card.dimen, opened.titlebar.right_button.dimen
    gesture("tap", Geom:new{ x = math.floor((arrow.x + arrow.w + close.x) / 2), y = arrow.y + 2 })
    assert(top() == opened, "The gap between Next and Close must not trigger either control")
    local second_card = turnCard(opened, "next_card", true)
    assert(second_card.item.id == cards[2].id and second_card.navigation.index == 2)
    assert(second_card.previous_card.enabled and not second_card.next_card.enabled)
    assertCaption(second_card, cards[2].note, "Definition source: Dictionary")
    shot(output, "run-next-card")
    registerCard(second_card, "run-next-card")
    assertSameFrame(second_card, single_frame)
    local returned_card = turnCard(second_card, "previous_card")
    assert(returned_card.item.id == cards[1].id)
    UIManager:forceRePaint()
    close = returned_card.titlebar.right_button.dimen
    gesture("tap", Geom:new{ x = close.x + 2, y = close.y + 2 })
    assert(top() == popup, "Tapping the Close edge next to an enabled arrow should return to the same definition")
    selectDefinition(popup, 3, 18):getButtonById("save_definition").callback()
    acceptNewCard()
    dismiss("Definition saved to Vocabulary.")
    local with_repeat = notes.getCards("run")
    local repeated_definition_count = 0
    for _, card in ipairs(with_repeat) do
        if card.note:find("Operate a business", 1, true) then
            repeated_definition_count = repeated_definition_count + 1
        end
    end
    assert(#with_repeat == 3 and repeated_definition_count == 2, "An intentional repeat replaced a saved card")
    assert(notes.getCardById(cards[1].id) and notes.getCardById(cards[2].id))
    testCrowdedHeader(cards[1], popup)
    popup:onClose()
    reviewCards(with_repeat, cards, dictionary_card_id, single_frame)
end
