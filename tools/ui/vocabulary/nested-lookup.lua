local Event = require("ui/event")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")

local fixture, checkReviewLookupOwner = ...
local tapCenter = fixture.controls.tapCenter
local openDictionaryCard = fixture.lookup.openDictionaryCard
local selectDefinition = fixture.lookup.selectDefinition
local waitForLookup = fixture.lookup.waitForLookup
local checkAmbiguousBookAliases = fixture.secondBook.checkAmbiguousBookAliases
local checkSecondBookTitle = fixture.secondBook.checkSecondBookTitle
local vocabularyRow = fixture.state.vocabularyRow

return function(session, notes, updated, db_path, original)
    local reader, popup = session.reader, session.popup
    local output, finish = session.output, session.finish
    local nested = selectDefinition(popup)
    nested:getButtonById("lookup_selection").callback()
    waitForLookup(reader, popup, function(child)
        local child_button = assert(child.button_table:getButtonById("vocabulary"))
        assert(child.lookupword == "person" and child_button.text == "Add to Vocabulary")
        child_button.callback()
        local comparison = UIManager:getTopmostVisibleWidget()
        if comparison.comparison then comparison.button_table:getButtonById("add_new_card").callback() end
        local root_cards = assert(notes.getCards("Reader"))
        assert(#root_cards == 2 and not vocabularyRow("person"),
            "Nested Dictionary didn't preserve the original selected word")
        local nested_card = root_cards[1].id == updated[10] and root_cards[2] or root_cards[1]
        assert(nested_card.definition_word == "person" and nested_card.source == updated[7])
        local nested_db = SQ3.open(db_path)
        local remove_nested = nested_db:prepare("DELETE FROM vocabulary WHERE id = ?")
        remove_nested:bind(nested_card.id):step()
        remove_nested:close()
        nested_db:close()
        local seeded = notes.capture("person", "A related definition", reader, original)
        assert(seeded.source)
        seeded.prev_context = "A "
        seeded.next_context = " opens a book to check how the highlight menu looks."
        assert(notes.addWord(seeded))
        local saved = assert(vocabularyRow("person"))
        assert(saved[2] == "Renamed source",
            "Adding from the same book after renaming used source group " .. tostring(saved[2]))
        child:refreshVocabularyAction()
        openDictionaryCard(child)
        local card = UIManager:getTopmostVisibleWidget()
        UIManager:forceRePaint()
        tapCenter(card.source_quote.dimen)
        local passage = assert(card._book_passage)
        assert(UIManager:getTopmostVisibleWidget() == passage and UIManager:isWidgetShown(card))
        passage:handleEvent(Event:new("Back"))
        assert(UIManager:getTopmostVisibleWidget() == card and UIManager:isWidgetShown(child)
            and UIManager:isWidgetShown(popup), "Preview lost the nested Dictionary chain")
        card:onClose()
        child:onHoldClose()
        checkAmbiguousBookAliases(reader, notes)
        checkReviewLookupOwner(reader, output, function(ok, err)
            if not ok then finish(ok, err); return end
            checkSecondBookTitle(reader, finish)
        end)
    end, finish)
end
