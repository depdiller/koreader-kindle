local UIManager = require("ui/uimanager")

return function(session)
    local reader, output, screen, highlight = session.reader, session.output, session.screen, session.highlight
    local dictionary, assistant, top, tap = session.dictionary, session.assistant, session.top, session.tap
    local pressIcon, assertCleared, replaceQuery = session.pressIcon, session.assertCleared, session.replaceQuery

    session.restore_query()
    local answer_callback
    session.restore_query = replaceQuery(function(_, config, callback)
        assert(config.features.selection_data.text == "Reader")
        answer_callback = callback
    end)
    assistant.settings:saveSetting("dictionary_popup_actions", { "dictionary" })
    pressIcon("hl.dict")
    local popup = assert(dictionary.dict_window)
    tap(assert(popup.button_table:getButtonById("koa_dictionary_dictionary")))
    local response = "**One who reads.**\n\nExample: The reader turned a page."
    assert(answer_callback, "Dict AI did not send the dictionary request")(true, response)
    UIManager:forceRePaint()
    local answer = top()
    assert(answer:isDefinitionView() and answer.configuration._rerun_action.id == "dictionary")
    local notes = assert(package.loaded.vocab_notes)
    local button = assert(answer.button_table:getButtonById("vocab_add"))
    assert(button.text == "Add to Vocabulary" and not notes.hasWord("Reader"))
    tap(button)
    local saved = assert(notes.getCard("Reader"))
    assert(saved.note == response and notes.resolveSource(saved, reader) == highlight.selected_text.pos0,
        "Dict AI did not keep the complete displayed answer and its book selection")
    if top() ~= answer then UIManager:close(top()) end
    assert(button.text == "Add to Vocabulary" and saved.definition_kind == "ai"
        and saved.definition_word == "Reader")
    assert(button.hold_callback, "Dict AI lost access to the saved card")()
    UIManager:forceRePaint()
    local card = top()
    assert(card.title == "Reader" and card.text:find("The reader turned a page.", 1, true))
    UIManager:forceRePaint()
    screen:shot(output .. "/dict-ai-saved-card.png")
    card:onShowMenu()
    local card_menu = top()
    for _, row in ipairs(card_menu.buttons_table or card_menu.buttons) do
        for _, command in ipairs(row) do
            if command.text == "Delete" then command.callback() end
        end
    end
    local confirm = top()
    assert(confirm.text == "Delete this Vocabulary card?")
    confirm.ok_callback()
    assert(not notes.hasWord("Reader") and top() == answer)
    UIManager:close(answer)
    if UIManager:isWidgetShown(popup) then popup:onClose() end
    assertCleared("Closing the saved Dict AI answer")
end
