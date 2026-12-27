return function(session, toolbar, reply)
    local UIManager = session.UIManager
    local tap = session.tap
    local tapButton = session.tapButton
    local observe = session.observe
    local reader = session.reader
    local output = session.output
    local Viewer = session.Viewer
    local language = session.language
    local screen = session.screen
    local actions = session.actions
    local viewer = session.viewer
    local check = session.check
    local showMore = session.showMore

    tapButton(reply)
    local dialog = assert(viewer._reply_dialog)
    assert(dialog:isKeyboardVisible())
    local keyboard = dialog._input_widget.keyboard
    assert(keyboard:getKeyboardLayout() == language)
    local button_table = dialog.button_table
    local close, send = button_table:getButtonById("close"), button_table:getButtonById("send")
    assert(dialog.title == "Reply" and close.text == "Cancel" and send.text == "Send")
    check("reply-close", close)
    check("reply-send", send)
    assert(dialog.dialog_frame.dimen.y + dialog.dialog_frame.dimen.h <= keyboard.dimen.y,
        "Reply overlaps its keyboard")
    assert(close.dimen.y + close.dimen.h <= keyboard.dimen.y and send.dimen.y + send.dimen.h <= keyboard.dimen.y,
        "Reply commands overlap the keyboard")
    assert(send.text_font_bold and not button_table:getButtonById("attached_passage").text_font_bold)
    tap(send.dimen.x + math.floor(send.dimen.w / 2), send.dimen.y + math.floor(send.dimen.h / 2))
    local empty_reply_notice = UIManager:getTopmostVisibleWidget()
    local submitted = actions.submitted
    assert(empty_reply_notice.text == "Type a reply first." and submitted == nil
        and viewer._reply_dialog == dialog and dialog:isKeyboardVisible(),
        string.format("Empty reply produced %s; submitted=%s, drawer=%s, keyboard=%s, current=%s",
            tostring(empty_reply_notice.text), tostring(submitted), tostring(viewer._reply_dialog == dialog),
            tostring(dialog:isKeyboardVisible()), tostring(dialog:getInputText())))
    screen:shot(output .. "/reply-empty.png")
    UIManager:close(empty_reply_notice)
    local draft = "Сохранённый черновик. Draft text."
    dialog:setInputText(draft, true)
    UIManager:forceRePaint()
    screen:shot(output .. "/reply.png")
    assert(viewer:captureState().reply_draft == draft)
    tapButton(close)
    assert(viewer.reply_draft == draft and not viewer._reply_dialog and not UIManager:isWidgetShown(keyboard))
    tapButton(reply)
    dialog = assert(viewer._reply_dialog)
    assert(dialog:getInputText() == draft)
    tapButton(dialog.button_table:getButtonById("send"))
    submitted = actions.submitted
    assert(submitted == draft and viewer.reply_draft == draft and not viewer._reply_dialog)
    observe(output, "keyboard-draft", {
        layout = keyboard:getKeyboardLayout(), draft = viewer.reply_draft, sent = submitted,
    })

    viewer:markChatSaved(false)
    assert(toolbar:getButtonById("save_destinations").text == "Save…")
    UIManager:forceRePaint()
    check("saved", toolbar:getButtonById("save_destinations"))
    viewer:markChatSaved(true)
    assert(toolbar:getButtonById("save_destinations").text == "Save…")
    UIManager:forceRePaint()
    check("saved-auto", toolbar:getButtonById("save_destinations"))

    local more = showMore()
    tapButton(more:getButtonById("pin_star"))
    local nested = assert(viewer._actions_menu)
    UIManager:close(viewer)
    assert(not UIManager:isWidgetShown(more) and not UIManager:isWidgetShown(nested)
        and not viewer._actions_menu, "Closing Chat left an owned submenu")

    local notebook_owner = Viewer:new{
        title = "Chat", text = "Chat attached to a book.",
        _plugin = reader.koassistant,
        configuration = { document_path = reader.document.file, features = {} },
    }
    UIManager:show(notebook_owner)
    UIManager:forceRePaint()
    local notebook_button = assert(notebook_owner.button_table:getButtonById("save_destinations"))
    assert(notebook_button.text == "Notebook…")
    tapButton(notebook_button)
    local nested_notebook = assert(notebook_owner._actions_menu)
    assert(nested_notebook.title == "Notebook" and nested_notebook:getButtonById("view_notebook"))
    UIManager:close(notebook_owner)
    assert(not UIManager:isWidgetShown(nested_notebook)
        and not notebook_owner._actions_menu, "Closing Chat left Notebook open")

    local autosaved = Viewer:new{
        title = "Chat", text = "Saved reply.",
        configuration = { features = { auto_save_all_chats = true } },
    }
    UIManager:show(autosaved)
    UIManager:forceRePaint()
    local save_button = autosaved.button_table:getButtonById("save_destinations")
    assert(save_button.text == "Save" and not save_button.enabled)
    check("autosaved", save_button)
    UIManager:close(autosaved)
end
