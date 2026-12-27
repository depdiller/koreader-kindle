return function(session)
    local UIManager = session.UIManager
    local Device = session.Device
    local Dialogs = session.Dialogs
    local tapButton = session.tapButton
    local reader = session.reader
    local point = session.point
    local plugin = session.plugin
    local output = session.output
    local translate = session.translate
    local respond = session.respond
    local current = session.current
    local openTranslationMenu = session.openTranslationMenu

    reader.highlight:onHold(nil, { pos = point })
    local selection = assert(reader.highlight.selected_text)
    reader.highlight:clear()
    Dialogs.executeDirectAction(reader, translate, selection.text, { features = {
        selection_data = selection, translate_hide_highlight_mode = "always_hide",
        translation_language = "English", translation_use_primary = false, auto_save_all_chats = false,
        translate_note_content = "response",
    } }, plugin)
    respond(true, "A person who reads.")
    local passage_translation = current("A person who reads.")
    assert(passage_translation.translate_hide_quote)
    local original = assert(openTranslationMenu(passage_translation):getButtonById("toggle_quote"))
    assert(original.text == "Show Original")
    tapButton(original)
    assert(not passage_translation.translate_hide_quote and passage_translation.text:find(selection.text, 1, true))
    local markdown = passage_translation.render_markdown
    tapButton(assert(openTranslationMenu(passage_translation):getButtonById("toggle_markdown")))
    assert(passage_translation.render_markdown ~= markdown)
    tapButton(assert(openTranslationMenu(passage_translation):getButtonById("toggle_markdown")))
    assert(passage_translation.render_markdown == markdown)
    local note_button = assert(passage_translation.button_table:getButtonById("save_to_note"))
    assert(note_button.icon == "hl.note" and note_button.enabled)
    local target = require("kindle_action_layout").target()
    local row = passage_translation.button_table.buttons_layout
    assert(#row == 1 and #row[1] == 3)
    for _, button in ipairs(row[1]) do
        assert(button.dimen.w >= target and button.dimen.h >= target, "AI Translate touch target is too small")
    end
    Device.screen:shot(output .. "/ai-translate-toolbar.png")
    local menu = openTranslationMenu(passage_translation)
    local settings_height = menu:getContentSize().h
    tapButton(assert(menu:getButtonById("more_settings")))
    local more_settings = assert(passage_translation._actions_menu)
    assert(more_settings ~= menu and more_settings:getButtonById("font_size")
        and more_settings:getButtonById("alignment"), "AI Translate hid text settings")
    assert(more_settings:onClose())
    assert(menu:onClose())
    UIManager:forceRePaint()

    -- Leave less room below the icon than the menu needs, as after dragging the viewer down.
    local screen = Device.screen
    local icon = passage_translation._titlebar.left_button.image.dimen
    local shift = screen:getHeight() - math.floor(settings_height / 2) - icon.y - icon.h
    passage_translation.movable:_moveBy(0, shift)
    UIManager:forceRePaint()
    menu = openTranslationMenu(passage_translation)
    local box = menu:getContentSize()
    icon = passage_translation._titlebar.left_button.image.dimen
    assert(box.y >= 0 and box.y + box.h == icon.y,
        "AI Translate settings should attach to the top of their icon when there is no room below")
    screen:shot(output .. "/ai-translate-settings-above.png")
    UIManager:close(menu)
    passage_translation.movable:_moveBy(0, -shift)
    UIManager:forceRePaint()

    local annotations = reader.annotation.annotations
    local annotation_count = #annotations
    tapButton(note_button)
    local note_editor
    for _, window in ipairs(UIManager._window_stack) do
        if window.widget.title == "Edit note" and window.widget._input_widget then
            note_editor = window.widget
        end
    end
    assert(note_editor and note_editor:getInputText() == "A person who reads."
        and #annotations == annotation_count + 1 and not UIManager:isWidgetShown(passage_translation),
        string.format("Expected an editor with the translation: input %q, annotations %d (was %d), viewer open %s",
            note_editor and note_editor:getInputText() or "", #annotations, annotation_count,
            tostring(UIManager:isWidgetShown(passage_translation))))
    tapButton(assert(note_editor.button_table:getButtonById("close")))
    assert(#annotations == annotation_count and UIManager:getTopmostVisibleWidget() == reader,
        "Cancelling the translation note should return to reading")
end
