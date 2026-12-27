return function(session)
    local UIManager = session.UIManager
    local Device = session.Device
    local Dialogs = session.Dialogs
    local observe = session.observe
    local tapButton = session.tapButton
    local selectDefinition = session.selectDefinition
    local openMatchingCard = session.openMatchingCard
    local reader = session.reader
    local plugin = session.plugin
    local output = session.output
    local single_card = session.single_card
    local translate = session.translate
    local quote = session.quote
    local book_selection = session.book_selection
    local notes = session.notes
    local respond = session.respond
    local current = session.current
    local assertPending = session.assertPending
    local tapLabel = session.tapLabel
    local openTranslationMenu = session.openTranslationMenu

    Dialogs.executeDirectAction(reader, translate, quote, { features = {
        translation_language = "English", translation_use_primary = false, auto_save_all_chats = false,
        selection_data = not single_card and { text = quote, pos0 = book_selection.pos0, pos1 = book_selection.pos1 } or nil,
    } }, plugin)
    respond(true, "Previous translation")
    local previous_translation = current("Previous translation")
    local menu = openTranslationMenu(previous_translation)
    local menu_icon = previous_translation._titlebar.left_button.image.dimen
    assert(menu:getContentSize().y == menu_icon.y + menu_icon.h,
        "AI Translate settings should open at the bottom of their icon when they fit")
    Device.screen:shot(output .. "/ai-translate-settings.png")
    local language_button = assert(menu:getButtonById("change_language"))
    assert(language_button.text == "Translate to Russian")
    tapButton(language_button)
    assert(not previous_translation._actions_menu, "One alternative language opened a picker")
    local language = { label = "Translate Language", language = "Russian" }
    assertPending(previous_translation, language)
    respond(false, nil, "Cancelled", nil, nil, "Incomplete translation", true)
    local stopped = UIManager:getTopmostVisibleWidget()
    assert(stopped.title == "Stopped · partial answer" and stopped.text == "Incomplete translation"
        and current("Previous translation") == previous_translation
        and previous_translation.configuration.features.translation_language == "English")
    Device.screen:shot(output .. "/ai-translate-language-stopped.png")
    tapButton(stopped.button_table:getButtonById("retry"))
    assertPending(previous_translation, language)
    respond(false, nil, "Cancelled before output", nil, nil, nil, true)
    local empty_stop = UIManager:getTopmostVisibleWidget()
    assert(empty_stop.text == "Regeneration stopped." and current("Previous translation") == previous_translation)
    empty_stop.ok_callback()
    UIManager:close(empty_stop)
    assertPending(previous_translation, language)
    respond(false, nil, "Unavailable target")
    local unavailable = UIManager:getTopmostVisibleWidget()
    assert(unavailable.cancel_text == "Keep answer" and current("Previous translation") == previous_translation)
    unavailable.ok_callback()
    UIManager:close(unavailable)
    assertPending(previous_translation, language)
    respond(true, "Completed translation")
    local translated = current("Completed translation")
    assert(translated.translate_view and translated.configuration.features.translation_language == "Russian"
        and not UIManager:isWidgetShown(previous_translation))
    local toolbar = translated.button_table
    assert(#toolbar.buttons_layout == 1 and #toolbar.buttons_layout[1] == (single_card and 2 or 3),
        "AI Translate should display only available actions in one toolbar row")
    local copy_button = assert(toolbar:getButtonById("copy_chat"))
    local save_card = assert(toolbar:getButtonById("vocab_add"))
    assert(copy_button.icon == "hl.copy" and save_card.text == "Add to Vocabulary"
        and not save_card.label_widget:isTruncated())
    Device.screen:shot(output .. "/ai-translate-save-card.png")
    tapButton(copy_button)
    assert(Device.input.getClipboardText():find("Completed translation", 1, true))
    UIManager:close(UIManager:getTopmostVisibleWidget())
    tapButton(save_card)
    local saved = assert(notes.getCard(quote:lower()))
    assert(saved.word == quote and saved.note == "Completed translation" and (single_card or saved.definition_kind == "ai_translation")
        and not notes.hasWord("Unique"), "AI Translate did not save the whole selection and latest answer")
    local notice = UIManager:getTopmostVisibleWidget()
    if notice ~= translated then UIManager:close(notice) end
    local save_selection = selectDefinition(translated, "Completed")
    Device.screen:shot(output .. "/ai-translate-save-definition.png")
    tapButton(save_selection)
    if single_card then
        local compare = UIManager:getTopmostVisibleWidget()
        assert(compare.title == "Compare definitions")
        tapLabel(compare, "Keep current")
        assert(notes.getDefinition(quote) == "Completed translation")
        tapButton(save_selection)
        compare = UIManager:getTopmostVisibleWidget()
        assert(compare.title == "Compare definitions")
        tapLabel(compare, "Replace definition")
        assert(notes.getDefinition(quote:upper()) == "Completed" and not translated._text_selection_popup,
            "AI Translate did not replace the definition with the selected fragment")
        observe(output, "selected-action", {
            quote = saved.word, fragment = notes.getDefinition(quote:upper()),
        })
        notice = UIManager:getTopmostVisibleWidget()
        if notice ~= translated then UIManager:close(notice) end
        local view_card = assert(toolbar:getButtonById("vocab_add"))
        assert(view_card == save_card and view_card.text == "View card")
        tapButton(view_card)
        local card = UIManager:getTopmostVisibleWidget()
        assert(card.title == quote and card.text:find("Completed", 1, true)
            and not card.text:find("Completed translation", 1, true))
        Device.screen:shot(output .. "/ai-translate-vocabulary-card.png")
        UIManager:close(card)
    else
        local comparison = UIManager:getTopmostVisibleWidget()
        assert(comparison.comparison and comparison.item.id == saved.id)
        comparison:onClose()
        assert(UIManager:getTopmostVisibleWidget() == translated._text_selection_popup
            and notes.getCardById(saved.id).note == "Completed translation"
            and #notes.getCards(quote) == 1, "Cancelling changed the saved answer or closed its menu")
        tapButton(save_selection)
        comparison = UIManager:getTopmostVisibleWidget()
        assert(comparison.comparison and comparison.item.id == saved.id)
        tapButton(comparison.button_table:getButtonById("add_new_card"))
        local cards = assert(notes.getCards(quote:upper()))
        assert(#cards == 2 and notes.getCardById(saved.id).note == "Completed translation"
            and not translated._text_selection_popup,
            "AI Translate did not keep the full answer when saving a fragment")
        notice = UIManager:getTopmostVisibleWidget()
        if notice ~= translated then UIManager:close(notice) end
        local view_card = assert(toolbar:getButtonById("vocab_add"))
        assert(view_card == save_card and view_card.text == "View card")
        tapButton(view_card)
        local card = openMatchingCard("Completed")
        assert(card.title == quote and card.item.note == "Completed" and card.item.id ~= saved.id)
        assert(card.item.definition_kind == "ai_translation"
            and card.scroll_text_w.text_widget.definition_source.text == "Definition source: AI translation")
        Device.screen:shot(output .. "/ai-translate-vocabulary-card.png")
        UIManager:close(card)
        assert(UIManager:getTopmostVisibleWidget() == translated)

        -- Replace the fragment in both directions without touching the full answer.
        local fragment = card.item
        for _, selected in ipairs({ "translation", "Completed" }) do
            tapButton(selectDefinition(translated, selected))
            comparison = openMatchingCard(fragment.note)
            assert(comparison.comparison and comparison.item.id == fragment.id)
            tapButton(assert(comparison.button_table:getButtonById("replace_card")))
            fragment = assert(notes.getCardById(fragment.id))
            assert(fragment.note == selected and fragment.definition_kind == "ai_translation"
                and fragment.definition_word == quote and fragment.source == saved.source
                and #notes.getCards(quote:upper()) == 2 and notes.getCardById(saved.id).note == saved.note
                and not translated._text_selection_popup, "AI Translate replaced the wrong definition")
            notice = UIManager:getTopmostVisibleWidget()
            if notice ~= translated then UIManager:close(notice) end
            assert(UIManager:getTopmostVisibleWidget() == translated)
        end
        observe(output, "selected-action", { quote = saved.word, fragment = fragment.note })
    end
    UIManager:close(translated)
end
