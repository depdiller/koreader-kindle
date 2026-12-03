local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local InputDialog = require("ui/widget/inputdialog")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local dbg = require("dbg")
local time = require("ui/time")

return function(reader, point, output, finish)
    local screen = Device.screen
    local threshold = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
    local highlight, bookmark = reader.highlight, reader.bookmark
    local input_new, text_new, get_height = InputDialog.new, TextViewer.new, screen.getHeight
    local original_verbose = dbg.v
    local phase
    local refresh = assert(io.open(output .. "/notes-refresh.tsv", "w"))
    local geometry = assert(io.open(output .. "/notes-geometry.tsv", "w"))
    refresh:write("phase\tmode\tx\ty\tw\th\n")
    geometry:write("state\trow\tcol\tlabel\tx\ty\tw\th\tsize_adjusted\tkeyboard_height\tvisible_lines\n")
    function dbg:v(message, update, ...)
        if phase and message == "triggering refresh" then
            local r = update.region
            assert(r.x >= 0 and r.y >= 0 and r.w > 0 and r.h > 0
                and r.x + r.w <= screen:getWidth() and r.y + r.h <= screen:getHeight(),
                "Out-of-bounds refresh " .. tostring(r))
            refresh:write(string.format("%s\t%s\t%d\t%d\t%d\t%d\n", phase, update.mode, r.x, r.y, r.w, r.h))
        end
        return original_verbose(self, message, update, ...)
    end

    local function stage(name)
        phase = name
        UIManager:forceRePaint()
        screen:shot(output .. "/" .. name .. ".png")
    end

    local function inspect(window, name)
        stage(name)
        local keyboard = window._input_widget
        local keyboard_height = keyboard and keyboard:getKeyboardDimen().h or 0
        local max_y = screen:getHeight() - keyboard_height
        local panel = (window.dialog_frame or window.frame).dimen
        assert(panel.y >= 0 and panel.y + panel.h <= max_y, "Dialog overlaps its keyboard: " .. tostring(panel))
        local text = assert(window._input_widget or window.scroll_text_w)
        local text_widget = text.text_widget
        if keyboard then text_widget = text_widget.text_widget end
        local visible_lines = text_widget.lines_per_page
        if keyboard then
            assert(visible_lines >= 2, "The note editor has room for only one line")
        elseif name == "bookmark-details-first" then
            assert(visible_lines >= 3, "Bookmark actions leave fewer than three lines of the note")
        end
        local layout = window.button_table.buttons_layout
        local offset = #layout - #(window.buttons_table or window.buttons)
        for ri = offset + 1, #layout do
            for ci, button in ipairs(layout[ri]) do
                local box = button.dimen
                assert(box.x >= 0 and box.y >= 0
                    and box.x + box.w <= screen:getWidth() and box.y + box.h <= max_y,
                    "Button disabled by clipping: " .. button.text .. " " .. tostring(box))
                geometry:write(string.format("%s\t%d\t%d\t%s\t%d\t%d\t%d\t%d\t%s\t%d\t%d\n",
                    name, ri, ci, button.text, box.x, box.y, box.w, box.h,
                    tostring(button.did_truncation_tweaks), keyboard_height, visible_lines))
                assert(box.w >= threshold and box.h >= threshold, "Small target " .. button.text)
                assert(not button.did_truncation_tweaks, "Reduced text " .. button.text)
            end
        end
    end

    local function tap(button, x_offset, y_offset)
        local box = button.dimen
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "tap",
            pos = Geom:new{
                x = box.x + (x_offset or math.floor(box.w / 2)),
                y = box.y + (y_offset or 2),
            },
            time = time.now(),
        }))
    end

    local function viewer_button(window, row, column)
        local layout = window.button_table.buttons_layout
        local offset = #layout - #window.buttons_table
        return layout[row + offset][column]
    end

    local function find_editor()
        for widget in UIManager:topdown_widgets_iter() do
            if widget._input_widget then return widget end
        end
    end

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
        tap(row[3], row[3].dimen.w - 2)
        assert(not UIManager:isWidgetShown(dialog) and not dialog:isKeyboardVisible(), "Save did not close the editor")
        return_to_book()
    end

    local ok, err = xpcall(function()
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

        local original = string.rep("A reader returned to the original passage. ", 32) .. "The final sentence."
        annotations[1].text = original
        highlight:showChooseHighlightDialog({ 1, 2 })
        local nav = UIManager:getTopmostVisibleWidget()
        assert(nav.text == annotations[1].note)
        inspect(nav, "note-viewer-first")
        local actions_button = assert(nav.button_table:getButtonById("book_note_actions"))
        tap(actions_button)
        local actions = UIManager:getTopmostVisibleWidget()
        UIManager:forceRePaint()
        local popup, button = actions.dimen, actions_button.dimen
        local gap = math.max(button.y - popup.y - popup.h, popup.y - button.y - button.h)
        local size = require("ui/size")
        assert(actions ~= nav and gap >= 0 and gap <= size.padding.small + size.border.window + size.padding.button,
            ("Book note More opened %d px from its button"):format(gap))
        assert(actions.dimen.x < actions_button.dimen.x + actions_button.dimen.w
            and actions.dimen.x + actions.dimen.w > actions_button.dimen.x)
        local frame = nav.frame.dimen
        assert(actions.dimen.x > frame.x and actions.dimen.x + actions.dimen.w < frame.x + frame.w,
            "Book note More extends past the note window")
        stage("note-actions")
        UIManager:sendEvent(Event:new("Gesture", { ges = "tap", pos = Geom:new{ x = 1, y = 1 }, time = time.now() }))
        assert(UIManager:getTopmostVisibleWidget() == nav and not nav._note_actions,
            "Outside tap did not dismiss only the note menu")
        local source = assert(nav.button_table:getButtonById("full_book_passage"))
        tap(source)
        local full = UIManager:getTopmostVisibleWidget()
        assert(full.text == original and UIManager:isWidgetShown(nav))
        full:onClose()
        assert(UIManager:getTopmostVisibleWidget() == nav)
        phase = "note-next-tap"
        tap(assert(nav.button_table:getButtonById("next_note")))
        local next_nav = UIManager:getTopmostVisibleWidget()
        assert(next_nav.text == annotations[2].note and not UIManager:isWidgetShown(nav), "Next did not replace viewer")
        inspect(next_nav, "note-viewer-next")
        phase = "note-previous-tap"
        tap(assert(next_nav.button_table:getButtonById("previous_note")), 2)
        assert(UIManager:getTopmostVisibleWidget().text == annotations[1].note, "Previous did not return to first note")
        local returned = UIManager:getTopmostVisibleWidget()
        UIManager:forceRePaint()
        tap(returned.button_table:getButtonById("book_note_actions"))
        local pending_actions = UIManager:getTopmostVisibleWidget()
        assert(pending_actions ~= returned)
        UIManager:close(returned)
        assert(not UIManager:isWidgetShown(pending_actions) and UIManager:getTopmostVisibleWidget() == reader,
            "Closing the note left its actions menu open")

        highlight:showChooseHighlightDialog({ 1, 2 })
        local owner = UIManager:getTopmostVisibleWidget()
        UIManager:forceRePaint()
        tap(assert(owner.button_table:getButtonById("book_note_actions")))
        local remove_menu = UIManager:getTopmostVisibleWidget()
        tap(assert(remove_menu:getButtonById("remove_book_note")))
        local confirmation = UIManager:getTopmostVisibleWidget()
        assert(confirmation.text == "Remove this note?" and UIManager:isWidgetShown(owner))
        UIManager:close(owner)
        assert(not UIManager:isWidgetShown(remove_menu) and not UIManager:isWidgetShown(confirmation)
            and UIManager:getTopmostVisibleWidget() == reader and #annotations == 2,
            "Closing the note viewer left its confirmation covering the book")

        bookmark:showBookmarkDetails(1)
        local details = UIManager:getTopmostVisibleWidget()
        assert(TextViewer.new == text_new, "Transient Details constructor escaped")
        inspect(details, "bookmark-details-first")
        tap(assert(details.button_table:getButtonById("full_book_passage")))
        local details_passage = UIManager:getTopmostVisibleWidget()
        assert(details_passage.text == original and UIManager:isWidgetShown(details))
        details_passage:onClose()
        UIManager:forceRePaint()
        tap(viewer_button(details, 1, 3))
        local next_details = UIManager:getTopmostVisibleWidget()
        assert(next_details ~= details and next_details.buttons_table[1][2].enabled
            and not next_details.buttons_table[1][3].enabled, "Details navigation did not advance")
        inspect(next_details, "bookmark-details-next")
        tap(viewer_button(next_details, 3, 2))
        local editor = assert(find_editor())
        assert(editor:getInputText() == annotations[2].note and editor:isKeyboardVisible(),
            "Edit from Details did not open the correct note")
        inspect(editor, "bookmark-details-editor")
        tap(editor.button_table:getButtonById("close"), 2)
        assert(UIManager:getTopmostVisibleWidget() == next_details and not editor:isKeyboardVisible(),
            "Cancel from Details did not restore the selected note")
        next_details:onClose()
        assert(UIManager:getTopmostVisibleWidget() == reader)

        highlight:deleteHighlight(2)
        highlight:deleteHighlight(1)
        highlight:onHold(nil, { pos = point })
        local ordinary = annotations[assert(highlight:saveHighlightFormatted(false))]
        highlight:clear()
        ordinary.note = "Text stored on an ordinary highlight."
        local persisted_note = ordinary.note
        local original_writer = highlight.writePdfAnnotation
        highlight.writePdfAnnotation = function(self, action, item, contents)
            assert(action == "content" and item == ordinary and contents == nil,
                "Deleting note text attempted to remove or overwrite the highlight")
            persisted_note = contents
        end
        local removed, remove_error = pcall(bookmark.deleteItemNote, bookmark, ordinary)
        highlight.writePdfAnnotation = original_writer
        assert(removed, remove_error)
        assert(ordinary.note == nil and persisted_note == nil and ordinary.drawer ~= "none",
            "Bookmarks removed the note text in KOReader without clearing embedded annotation contents")

        local unrelated = InputDialog:new{new_test_dialog = true}
        assert(InputDialog.new == input_new and TextViewer.new == text_new and screen.getHeight == get_height)
        assert(not unrelated.screen_margin and unrelated.width < screen:getWidth() * 0.9,
            "Unrelated InputDialog inherited note margins")
        unrelated:onCloseWidget()
    end, debug.traceback)
    dbg.v = original_verbose
    refresh:close()
    geometry:close()
    finish(ok, err)
end
