return function(session, first)
    local UIManager = session.UIManager
    local Event = session.Event
    local tapButton = session.tapButton
    local reader = session.reader
    local output = session.output
    local screen = session.screen
    local notes = session.notes
    local word = session.word
    local response = session.response
    local openDefinition = session.openDefinition
    local deleteCard = session.deleteCard

    local function tapLabel(viewer, text)
        local buttons = viewer.button_table or viewer.buttontable
        for _, row in ipairs(buttons.buttons_layout) do
            for _, button in ipairs(row) do
                if button.text == text then
                    tapButton(button)
                    return
                end
            end
        end
        error("Missing card action " .. text)
    end
    local card = assert(notes.getCard(word))
    assert(card.note == "Quick Define response" and card.source == first._vocabulary_entry.source,
        "Quick Define did not store only the selected definition with its source")
    local notification = UIManager:getTopmostVisibleWidget()
    if notification ~= first then UIManager:close(notification) end
    UIManager:close(first)

    local reopened, view = openDefinition()
    assert(view.enabled and view.text == "View card" and not view.label_widget:isTruncated(), "Quick Define did not reload the saved card state")
    screen:shot(output .. "/ai-vocab-saved.png")
    tapButton(view)
    local details = UIManager:getTopmostVisibleWidget()
    assert(details.title == word,
        "View card did not open the saved word")
    screen:shot(output .. "/ai-vocab-card.png")
    tapLabel(details, "Source details")
    local source_view = UIManager:getTopmostVisibleWidget()
    assert(source_view.title == "Source details" and not source_view.text:find("Renamed after the request", 1, true))
    local reading_position = reader.rolling.xpointer
    tapLabel(source_view, "View in book")
    local passage = assert(details._book_passage)
    assert(UIManager:getTopmostVisibleWidget() == passage and not UIManager:isWidgetShown(source_view))
    passage:handleEvent(Event:new("Back"))
    assert(UIManager:getTopmostVisibleWidget() == details and not details._book_passage
        and reader.rolling.xpointer == reading_position)
    details:handleEvent(Event:new("Close"))
    UIManager:forceRePaint()
    assert(UIManager:getTopmostVisibleWidget() == reopened and _G.ActiveChatViewer == reopened
        and reopened.text:find(response, 1, true), "Closing Vocabulary did not return to the original answer")
    tapButton(view)
    local reopened_details = UIManager:getTopmostVisibleWidget()
    assert(reopened_details.title == word and reopened_details._kindle_dialog_owner == reopened)
    UIManager:close(reopened)
    assert(not UIManager:isWidgetShown(reopened_details),
        "Closing an answer left its Vocabulary card open")

    assert(reader:handleEvent(Event:new("ShowVocabBuilder")))
    local existing_words = UIManager:getTopmostVisibleWidget()
    local another_answer, saved = openDefinition()
    tapButton(saved)
    local other_details = UIManager:getTopmostVisibleWidget()
    assert(other_details.title == word and other_details._kindle_dialog_owner == another_answer)
    UIManager:close(another_answer)
    assert(not UIManager:isWidgetShown(other_details) and UIManager:getTopmostVisibleWidget() == existing_words,
        "Closing an answer did not restore the already open Vocabulary")
    existing_words:onClose()

    local last_answer, saved_button = openDefinition()
    tapButton(saved_button)
    local card_to_delete = UIManager:getTopmostVisibleWidget()
    deleteCard(card_to_delete)
    assert(not notes.hasWord(word) and UIManager:getTopmostVisibleWidget() == last_answer
        and saved_button.text == "Add to Vocabulary" and not saved_button.label_widget:isTruncated(),
        "Deleting the card did not restore the full Add to Vocabulary label")
    UIManager:close(last_answer)
end
