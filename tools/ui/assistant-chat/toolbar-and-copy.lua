return function(session)
    local Device = session.Device
    local UIManager = session.UIManager
    local tap = session.tap
    local tapButton = session.tapButton
    local reader = session.reader
    local point = session.point
    local output = session.output
    local Viewer = session.Viewer
    local translate = session.translate
    local screen = session.screen
    local actions = session.actions
    local viewer = session.viewer
    local check = session.check
    local checkMenu = session.checkMenu
    local checkAttached = session.checkAttached

    UIManager:show(viewer)
    UIManager:forceRePaint()
    screen:shot(output .. "/chat.png")
    local toolbar = viewer.button_table
    assert(toolbar:getButtonById("close") == nil, "Chat has a duplicate Close")
    for _, row in ipairs(toolbar.buttons) do
        for _, spec in ipairs(row) do
            check(spec.id, toolbar:getButtonById(spec.id))
        end
    end
    local reply = toolbar:getButtonById("ask_another_question")
    assert(reply.text == "Reply…" and reply.text_font_bold
        and reply.dimen.w > toolbar:getButtonById("chat_actions").dimen.w)
    local save = toolbar:getButtonById("save_destinations")
    local more = toolbar:getButtonById("chat_actions")
    local save_label, reply_label = save.label_widget, reply.label_widget
    assert(reply_label.face.size == save_label.face.size and reply_label.bold and not save_label.bold
        and not reply_label:isTruncated() and not save_label:isTruncated(), "Chat toolbar typography")
    local copy = toolbar:getButtonById("copy_chat")
    assert(more.icon == "appbar.menu" and more.dimen.w == copy.dimen.w,
        "Chat menu should match the Copy touch target")
    assert(copy.dimen.y == more.dimen.y and more.dimen.y == save.dimen.y and more.dimen.y == reply.dimen.y,
        "Compact chat toolbar no longer fits on one row")
    local row = toolbar.buttons[1]
    for i = 1, #row - 1 do
        assert(not row[i].no_vertical_sep, "Chat toolbar needs a separator after " .. row[i].id)
    end
    tapButton(save)
    local destinations = UIManager:getTopmostVisibleWidget()
    screen:shot(output .. "/chat-save-menu.png")
    checkMenu("save-menu", destinations, save)
    assert(destinations.title == "Save reply")
    assert(toolbar:getButtonById("copy_chat").icon == "hl.copy")
    local notebook_button = assert(destinations:getButtonById("save_to_notebook"))
    tapButton(notebook_button)
    local notebook_menu = assert(viewer._actions_menu)
    assert(notebook_menu.title == "Notebook" and notebook_menu:getButtonById("append_chat"))
    checkAttached("notebook-menu", notebook_menu, notebook_button, destinations, viewer.frame.dimen)
    screen:shot(output .. "/chat-notebook-menu.png")
    tap(screen:getWidth() - 1, 0)
    assert(UIManager:isWidgetShown(destinations) and not UIManager:isWidgetShown(notebook_menu)
        and viewer._actions_menu == destinations, "Outside tap must close only Notebook")
    tapButton(destinations:getButtonById("save_chat"))
    local saved = actions.saved
    assert(saved and toolbar:getButtonById("save_destinations").text == "Save…")
    assert(toolbar:getButtonById("chat_actions").icon == "appbar.menu")
    tapButton(toolbar:getButtonById("copy_chat"))
    assert(UIManager:getTopmostVisibleWidget().text == translate("No chat to copy"))
    UIManager:close(UIManager:getTopmostVisibleWidget())
    UIManager:forceRePaint()

    local history = require("koassistant_message_history"):new()
    history:addUserMessage("Question for the clipboard fixture.")
    local raw_answer = ("Visible **formatting** and [source] metadata.\n\n"):rep(60)
        .. "\n```lua\n  a[1] = b ** c\n```\n\nLast authored line."
    history:addAssistantMessage(raw_answer)
    local highlight = reader.highlight
    highlight:onHold(nil, { pos = point })
    local word_selection = assert(highlight.selected_text)
    highlight:clear()
    local definition = Viewer:new{
        title = "Quick Define", text = "A book definition.", original_history = history,
        selection_data = word_selection, original_highlighted_text = word_selection.text,
        configuration = {
            document_path = reader.document.file,
            _rerun_action = { id = "quick_define" },
            features = { minimal_buttons = true },
        },
    }
    local annotations = reader.annotation.annotations
    local annotation_count = #annotations
    UIManager:show(definition)
    UIManager:forceRePaint()
    tapButton(assert(definition.button_table:getButtonById("dictionary_actions")))
    tapButton(assert(definition._actions_menu:getButtonById("save_destinations")))
    local save_menu = definition._actions_menu
    local book_note = save_menu and save_menu.getButtonById and save_menu:getButtonById("book_note")
    if book_note then tapButton(book_note) end
    local note_editor
    for widget in UIManager:topdown_widgets_iter() do
        if widget._input_widget then
            note_editor = widget
            break
        end
    end
    assert(note_editor and #annotations == annotation_count + 1,
        "Quick Define did not open a book note editor for the selected word")
    local note
    for _, item in ipairs(annotations) do
        if item.pos0 == word_selection.pos0 and item.pos1 == word_selection.pos1 then note = item end
    end
    assert(note and note.drawer == "none", "Quick Define created a highlight or extended the word")
    local cancel = assert(note_editor.button_table:getButtonById("close"))
    tapButton(cancel)
    assert(#annotations == annotation_count and UIManager:isWidgetShown(definition),
        "Cancel must remove only the new note and return to Quick Define")
    UIManager:close(definition)
    UIManager:forceRePaint()

    viewer.original_history = history
    viewer.configuration.features.copy_content = "ask"
    tapButton(toolbar:getButtonById("copy_chat"))
    assert(UIManager:getTopmostVisibleWidget().text == "Copied")
    assert(Device.input.getClipboardText() == raw_answer)
    UIManager:close(UIManager:getTopmostVisibleWidget())
    viewer.original_history = nil

    return toolbar, reply, history, raw_answer
end
