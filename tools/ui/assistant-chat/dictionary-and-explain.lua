return function(session)
    local UIManager = session.UIManager
    local Dialogs = session.Dialogs
    local Actions = session.Actions
    local tapButton = session.tapButton
    local selectDefinition = session.selectDefinition
    local reader = session.reader
    local plugin = session.plugin
    local single_card = session.single_card
    local book_selection = session.book_selection
    local notes = session.notes
    local respond = session.respond
    local current = session.current

    local headword = "Break new ground"
    Dialogs.executeDirectAction(reader, Actions.special.dictionary, headword, { features = {
        dictionary_text_mode = true, auto_save_all_chats = false, selection_data = book_selection,
    } }, plugin)
    respond(true, "Make an original discovery in a particular field.")
    local dictionary = current("Make an original discovery")
    assert(dictionary.title == "Dict AI")
    tapButton(selectDefinition(dictionary, "original discovery"))
    if single_card then
        local definition = assert(notes.getCard(headword:upper()))
        assert(definition.word == headword and definition.note == "original discovery"
            and dictionary.button_table:getButtonById("vocab_add").text == "View card",
            "Dict AI did not save the selected fragment to its original expression")
        if UIManager:getTopmostVisibleWidget() ~= dictionary then UIManager:close(UIManager:getTopmostVisibleWidget()) end
    else
        local definition = assert(notes.getCard(book_selection.text))
        assert(not notes.hasWord(headword) and definition.word == book_selection.text
            and definition.note == "original discovery"
            and definition.definition_kind == "ai" and definition.definition_word == headword
            and dictionary.button_table:getButtonById("vocab_add").text == "Add to Vocabulary",
            "Dict AI did not save the selected fragment to its original expression")
        if UIManager:getTopmostVisibleWidget() ~= dictionary then UIManager:close(UIManager:getTopmostVisibleWidget()) end
        tapButton(dictionary.button_table:getButtonById("vocab_add"))
        local choice = UIManager:getTopmostVisibleWidget()
        assert(choice.comparison and choice.item.id == definition.id
            and choice.comparison.entry.definition_word == headword)
        choice:onClose()
        assert(UIManager:getTopmostVisibleWidget() == dictionary)
    end
    UIManager:close(dictionary)

    local expression = "A reading expression"
    Dialogs.executeDirectAction(reader, Actions.highlight.explain, expression, { features = {
        auto_save_all_chats = false, selection_data = book_selection,
    } }, plugin)
    respond(true, "A shorter explanation appears here.")
    local explanation = current("A shorter explanation")
    tapButton(selectDefinition(explanation, "shorter explanation"))
    if single_card then
        assert(notes.getDefinition(expression) == "shorter explanation",
            "Explain did not save its selected fragment against the original expression")
    else
        local explained = assert(notes.getCard(expression))
        assert(explained.note == "shorter explanation" and explained.definition_kind == "koassistant",
            "Explain did not save its selected fragment and definition source")
    end
    if UIManager:getTopmostVisibleWidget() ~= explanation then UIManager:close(UIManager:getTopmostVisibleWidget()) end
    UIManager:close(explanation)
end
