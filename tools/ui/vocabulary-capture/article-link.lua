local session, showRun, compareLongDefinitions, goAi = ...
local assertCaption = session.cards.assertCaption
local findCard = session.cards.findCard
local openCard = session.cards.openCard
local turnCard = session.cards.turnCard
local dismiss = session.gestures.dismiss
local shot = session.gestures.shot
local top = session.gestures.top
local assertSameFrame = session.header.assertSameFrame
local registerCard = session.header.registerCard
local add = session.lookup.add
local bookLookup = session.lookup.bookLookup
local followLink = session.lookup.followLink
local notes = session.notes
local output = session.output
local reader = session.reader
local acceptNewCard = session.save.acceptNewCard
local onlyCard = session.save.onlyCard
local openNewDefinition = session.save.openNewDefinition
local supportsMultipleCards = session.supportsMultipleCards

return function(root, selection)
    shot(output, "went-dictionary")
    followLink(root, "go", function(child)
        assert(child.is_html and not child.highlight)
        shot(output, "went-go-dictionary")
        add(child)
        if not supportsMultipleCards then
            shot(output, "went-go-save-blocked")
            dismiss("Select text in a book to save its source.")
            assert(not notes.hasWord("went") and not notes.hasWord("go"))
            child:onClose()
            root:onClose()
            bookLookup("run", showRun)
            return
        end
        local first = onlyCard("went")
        assert(first.definition_kind == "dictionary" and first.definition_word == "go"
            and notes.resolveSource(first, reader) == selection.pos0 and not notes.hasWord("go"))
        local card = openCard(child, "went-go-card")
        assert(card.title == "went" and card.text:find("To move from one place to another.", 1, true))
        assertCaption(card, "To move from one place to another.", "Definition source: Dictionary ·", "go")
        assert(card.open_source, "The linked article lost View in book")
        local single_frame = card.frame.dimen:copy()
        card:onClose()
        followLink(child, "glossary", function(long)
            long.button_table:getButtonById("vocabulary").callback()
            local comparison = top()
            local paragraph = comparison.comparison.entry.note
            shot(output, "went-long-definition-choice")
            assert(comparison.new_definition_scroll.v_scroll_bar.enable, "Long candidate should scroll in place")
            local preview = openNewDefinition(comparison)
            assert(preview.text == paragraph and preview.scroll_text_w.v_scroll_bar)
            shot(output, "went-long-definition-preview")
            preview:onClose()
            assert(top() == comparison)
            acceptNewCard()
            local opened = openCard(long, "went-two-card-preview")
            assert(opened.navigation.count == 2)
            assertSameFrame(opened, single_frame)
            local long_card = findCard(opened, "A long reference article")
            assert(long_card.title == "went" and long_card.scroll_text_w.v_scroll_bar)
            assertCaption(long_card, "End of the reference article.", "Definition source: Dictionary ·", "glossary")
            shot(output, "went-long-card-start")
            registerCard(long_card, "went-long-card-start")
            assertSameFrame(long_card, single_frame)
            session.stage = "went-long-card-scroll"
            long_card.scroll_text_w:scrollToBottom()
            shot(output, "went-long-card-end")
            session.stage = nil
            assert(long_card.scroll_text_w.v_scroll_bar.high == 1)
            local direction = long_card.next_card.enabled and "next_card" or "previous_card"
            local reverse = direction == "next_card" and "previous_card" or "next_card"
            session.stage = "went-long-to-short"
            local short_card = turnCard(long_card, direction)
            assertCaption(short_card, "To move from one place to another.", "Definition source: Dictionary ·", "go")
            shot(output, "went-short-after-long")
            assertSameFrame(short_card, single_frame)
            session.stage = "went-short-to-long"
            local back = turnCard(short_card, reverse)
            shot(output, "went-long-after-short")
            session.stage = nil
            assert(back.scroll_text_w.v_scroll_bar.low == 0, "Opening a definition should start at its first line")
            back:onClose()
            assert(top() == long)
            local saved
            for _, item in ipairs(notes.getCards("went")) do
                if item.definition_word == "glossary" then saved = item end
            end
            assert(saved and notes.resolveSource(saved, reader) == selection.pos0
                and saved.note:find("End of the reference article.", 1, true))
            compareLongDefinitions(long, selection, single_frame)
            long:onClose()
            goAi(root, child, selection)
        end)
    end)
end
