local session, showRun = ...
local openCard = session.cards.openCard
local selectDefinition = session.gestures.selectDefinition
local add = session.lookup.add
local bookLookup = session.lookup.bookLookup
local waitForLookup = session.lookup.waitForLookup
local notes = session.notes
local reader = session.reader
local onlyCard = session.save.onlyCard

return function(popup, selected)
    selectDefinition(popup, 6):getButtonById("lookup_selection").callback()
    waitForLookup(popup, "advance", function(child)
        add(child)
        local saved = onlyCard("march")
        assert(saved.definition_kind == "dictionary" and saved.definition_word == "advance"
            and notes.resolveSource(saved, reader) == selected.pos0)
        assert(not notes.hasWord("advance"))
        local card = openCard(child, "march-nested-selection-card")
        card:onClose()
        child:onClose()
        popup:onClose()
        bookLookup("run", showRun)
    end)
end
