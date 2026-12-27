local UIManager = require("ui/uimanager")

return function(session)
    local reader, point, highlight, tap = session.reader, session.point, session.highlight, session.tap
    local viewer_button, find_editor = session.viewer_button, session.find_editor

    highlight:onHold(nil, { pos = point })
    local index = assert(highlight:saveHighlightFormatted(false))
    highlight:clear()
    local items = reader.annotation.annotations
    items[index].note = "First fixture note"
    local second = require("util").tableDeepCopy(items[index])
    second.note = "Second fixture note"
    items[index + 1] = second

    local function open_details()
        highlight:showHighlightNoteOrDialog(index)
        local note = UIManager:getTopmostVisibleWidget()
        tap(note.titlebar.left_button)
        tap(assert(UIManager:getTopmostVisibleWidget():getButtonById("highlight_menu")))
        tap(assert(note._highlight_menu).buttontable.buttons_layout[1][5])
        local details = UIManager:getTopmostVisibleWidget()
        assert(details._kindle_dialog_owner == note, "Details did not belong to Book note")
        return note, details
    end

    local note, details = open_details()
    for _, column in ipairs({ 3, 2, 4 }) do
        tap(viewer_button(details, 1, column))
        local replacement = UIManager:getTopmostVisibleWidget()
        assert(replacement._kindle_dialog_owner == note and not UIManager:isWidgetShown(details),
            "Details lost its Book note during navigation")
        details = replacement
    end
    tap(viewer_button(details, 4, 1))
    assert(UIManager:getTopmostVisibleWidget() == reader and not UIManager:isWidgetShown(note),
        "Go to bookmark left Book note covering the page")

    note, details = open_details()
    for _, action in ipairs({ { 2, 2 }, { 3, 2 } }) do
        local row, column = action[1], action[2]
        tap(viewer_button(details, row, column))
        local editor = assert(find_editor())
        assert(editor._kindle_dialog_owner == details and editor:isKeyboardVisible())
        editor:setInputText(row == 2 and "Edited passage" or "Edited note", true)
        tap(editor.button_table.buttons_layout[1][row])
        local replacement = UIManager:getTopmostVisibleWidget()
        assert(replacement._kindle_dialog_owner == note and not UIManager:isWidgetShown(details)
            and not UIManager:isWidgetShown(editor) and not editor:isKeyboardVisible(),
            "Saving from Details did not return to the same Book note context")
        details = replacement
        tap(viewer_button(details, row, column))
        editor = assert(find_editor())
        tap(editor.button_table:getButtonById("close"))
        assert(UIManager:getTopmostVisibleWidget() == details and not editor:isKeyboardVisible())
    end
    assert(items[index].text == "Edited passage" and items[index].note == "Edited note")

    tap(viewer_button(details, 3, 1))
    local confirmation = UIManager:getTopmostVisibleWidget()
    assert(confirmation.text == "Remove this bookmark?")
    confirmation:onClose()
    assert(UIManager:getTopmostVisibleWidget() == details and items[index].note == "Edited note")
    tap(viewer_button(details, 3, 1))
    confirmation = UIManager:getTopmostVisibleWidget()
    UIManager:close(note)
    assert(not UIManager:isWidgetShown(confirmation) and not UIManager:isWidgetShown(details)
        and UIManager:getTopmostVisibleWidget() == reader, "Closing Book note left a stale confirmation")

    for _, action in ipairs({ { 2, 2 }, { 3, 2 } }) do
        note, details = open_details()
        tap(viewer_button(details, action[1], action[2]))
        local editor = assert(find_editor())
        UIManager:close(details)
        assert(UIManager:getTopmostVisibleWidget() == note and not UIManager:isWidgetShown(editor)
            and not editor:isKeyboardVisible(), "Closing Details left an editor or keyboard on screen")
        note:onClose()
    end

    note, details = open_details()
    tap(viewer_button(details, 3, 1))
    confirmation = UIManager:getTopmostVisibleWidget()
    tap(confirmation.movable[1][1][3].buttons_layout[1][2])
    assert(not UIManager:isWidgetShown(confirmation) and not UIManager:isWidgetShown(details)
        and #items == 1 and items[1] == second, "Confirming removal did not remove the selected annotation")
    if UIManager:isWidgetShown(note) then note:onClose() end
end
