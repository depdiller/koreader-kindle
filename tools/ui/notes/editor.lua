local InputDialog = require("ui/widget/inputdialog")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")

return function(session)
    local reader, point, screen, highlight = session.reader, session.point, session.screen, session.highlight
    local input_new, text_new, get_height = session.input_new, session.text_new, session.get_height
    local stage, inspect, tap, find_editor = session.stage, session.inspect, session.tap, session.find_editor

    local function edit_new()
        highlight:onHold(nil, { pos = point })
        assert(highlight.selected_text and highlight.selected_text.text == "Reader")
        highlight:onHoldRelease()
        UIManager:forceRePaint()
        local menu = highlight.highlight_dialog
        local function findButton(label, icon)
            for row, specs in ipairs(menu.buttons) do
                for index, spec in ipairs(specs) do
                    if spec.text == label or (icon and spec.icon == icon) then
                        return menu.buttontable.buttons_layout[row][index]
                    end
                end
            end
        end
        local note = findButton("Add note…", "hl.note")
        if not note then
            tap(assert(findButton("More…") or findButton("Book actions…")))
            UIManager:forceRePaint()
            menu = highlight.highlight_dialog
            note = findButton("Add note…", "hl.note")
        end
        tap(assert(note), nil, 12)
        local dialog = assert(find_editor(), "Book note editor did not open")
        assert(dialog._input_widget and dialog:isKeyboardVisible(), "Book note editor and keyboard did not open")
        assert(InputDialog.new == input_new and TextViewer.new == text_new and screen.getHeight == get_height,
            "Transient note hooks escaped construction")
        return dialog
    end

    local function return_to_book()
        assert(UIManager:getTopmostVisibleWidget() == reader
            and not highlight.highlight_dialog and not highlight.selected_text,
            "The original selection menu remained open after editing")
    end

    local function create_note(body, name, check_paging)
        local dialog = edit_new()
        inspect(dialog, name)
        if check_paging then
            local selected = reader.annotation.annotations[1].text
            tap(dialog.button_table.buttons_layout[1][2], 2)
            assert(dialog:getInputText() == selected, "Paste did not keep the selected text")
            dialog:setInputText(body)
            tap(assert(dialog.button_table:getButtonById("book_passage")))
            local passage = UIManager:getTopmostVisibleWidget()
            assert(passage.text == selected and not dialog:isKeyboardVisible())
            UIManager:close(passage)
            assert(dialog:getInputText() == body and dialog:isKeyboardVisible(),
                "Closing the full passage through UIManager lost the draft or keyboard")
            local up = dialog.button_table:getButtonById("up")
            dialog._input_widget:scrollToBottom()
            UIManager:forceRePaint()
            local at_bottom = dialog._input_widget.text_widget.text_widget.virtual_line_num
            if up.enabled then
                tap(up, 2)
                assert(dialog._input_widget.text_widget.text_widget.virtual_line_num < at_bottom, "Up did not scroll the note")
            end
            dialog:reinit()
            inspect(dialog, name .. "-reinit")
            assert(dialog:getInputText() == body and dialog:isKeyboardVisible(), "Reinit lost text or keyboard")
        else
            dialog:setInputText(body)
        end
        local row = dialog.button_table.buttons_layout[1]
        assert(row[3].label_widget.bold, "Save note lost its bold label")
        tap(row[3], row[3].dimen.w - 2)
        assert(not UIManager:isWidgetShown(dialog) and not dialog:isKeyboardVisible(), "Save did not close the editor")
        return_to_book()
    end

    if os.getenv("KINDLE_UI_NOTE_RU") == "1" then
        require("gettext").changeLang("ru")
    end
    reader.view.highlight.note_mark = "sideline"
    reader.view:setupNoteMarkPosition()
    stage("book-before")
    local dialog = edit_new()
    inspect(dialog, "note-editor-cancel")
    dialog:setInputText("This draft is discarded")
    tap(dialog.button_table:getButtonById("close"), 2)
    assert(#reader.annotation.annotations == 0 and not UIManager:isWidgetShown(dialog)
        and not dialog:isKeyboardVisible(), "Cancel retained a draft, annotation or keyboard")
    return_to_book()

    local first_text = string.rep("A longer multiline note keeps its first line and remains editable.\n", 36) .. "Last line."
    local second_text = "Second overlapping note."
    create_note(first_text, "note-editor", true)
    create_note(second_text, "note-editor-second", false)
    local annotations = reader.annotation.annotations
    assert(#annotations == 2, "Overlapping notes were collapsed")
    assert(annotations[1].drawer == "none" and annotations[2].drawer == "none", "Note painted a highlight")
    stage("book-with-marks")
    return annotations
end
