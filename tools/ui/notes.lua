local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local InputDialog = require("ui/widget/inputdialog")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local dbg = require("dbg")
local time = require("ui/time")

local function pendingPageRequest(view)
    return view.requests and view.requests.pending or view.page_request
end

return function(reader, point, output, finish)
    local screen = Device.screen
    local threshold = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
    local highlight, bookmark = reader.highlight, reader.bookmark
    local input_new, text_new, get_height = InputDialog.new, TextViewer.new, screen.getHeight
    local original_verbose = dbg.v
    local phase
    local refresh = assert(io.open(output .. "/notes-refresh.tsv", "w"))
    local geometry = assert(io.open(output .. "/notes-geometry.tsv", "w"))
    local function done(ok, err)
        dbg.v = original_verbose
        refresh:close()
        geometry:close()
        finish(ok, err)
    end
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
        local buttons = window.button_table
        local layout = buttons.buttons_layout
        local up, down = buttons:getButtonById("up"), buttons:getButtonById("down")
        if keyboard and up and down then
            for _, row in ipairs(window.buttons) do
                for i = 2, #row - 1 do
                    if row[i].id == "up" and row[i + 1].id == "down" then
                        assert(row[i - 1].no_vertical_sep == false,
                            "There is no divider before the scroll group")
                        assert(row[i].no_vertical_sep == true, "The scroll arrows are split into two groups")
                    end
                end
            end
        end
        local offset = #layout - #(window.buttons_table or window.buttons)
        for ri = offset + 1, #layout do
            local font_size
            local bold_count = 0
            for ci, button in ipairs(layout[ri]) do
                local box = button.dimen
                local label = button.text or button.icon
                assert(box.x >= 0 and box.y >= 0
                    and box.x + box.w <= screen:getWidth() and box.y + box.h <= max_y,
                    "Button disabled by clipping: " .. label .. " " .. tostring(box))
                geometry:write(string.format("%s\t%d\t%d\t%s\t%d\t%d\t%d\t%d\t%s\t%d\t%d\n",
                    name, ri, ci, label, box.x, box.y, box.w, box.h,
                    tostring(button.did_truncation_tweaks), keyboard_height, visible_lines))
                assert(box.w >= threshold and box.h >= threshold, "Small target " .. label)
                assert(not button.did_truncation_tweaks, "Reduced text " .. label)
                if button.text and not button.icon and button ~= up and button ~= down then
                    local text_label = button.label_widget
                    font_size = font_size or text_label.face.size
                    assert(font_size == text_label.face.size, "Different text sizes in " .. name .. ": " .. label)
                    if text_label.bold then bold_count = bold_count + 1 end
                end
            end
            assert(bold_count <= 1, "Multiple bold buttons in " .. name)
        end
    end

    local function tap(button, x_offset, y_offset)
        UIManager:forceRePaint()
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

    local function check_details_lifecycle()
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

    local function check_preview_book_switch()
        assert(UIManager:getTopmostVisibleWidget() == reader)
        assert(reader.annotation.annotations[1].note)
        highlight:showHighlightNoteOrDialog(1)
        local old_note = UIManager:getTopmostVisibleWidget()
        local thumbnail = reader.thumbnail
        local get_thumbnail = rawget(thumbnail, "getPageThumbnail")
        local batch, callback
        thumbnail.getPageThumbnail = function(_, _, _, _, request, complete)
            assert(not batch, "The preview sent multiple requests before switching books")
            batch, callback = request, complete
        end
        local clicked, click_error = xpcall(function()
            tap(assert(old_note.button_table:getButtonById("view_note_page")))
        end, debug.traceback)
        thumbnail.getPageThumbnail = get_thumbnail
        if not clicked then error(click_error, 0) end
        local preview = assert(old_note._book_passage)
        assert(batch and pendingPageRequest(preview) == batch and not preview.image, "No pending preview to cancel")
        local timer = assert(batch.timeout or preview.page_timeout)
        local function timer_count()
            local count = 0
            for _, task in ipairs(UIManager._task_queue) do
                if task.action == timer then count = count + 1 end
            end
            return count
        end
        assert(timer_count() == 1, "The pending preview is missing its deadline")
        local old_path = reader.document.file
        local sibling_path = old_path .. ".preview-sibling.txt"
        local file = assert(io.open(sibling_path, "w"))
        assert(file:write(string.rep("A second book used to check preview cancellation.\n\n", 50)))
        assert(file:close())
        stage("page-preview-switch-pending")

        reader:switchDocument(sibling_path, true, function(opened)
            UIManager:tickAfterNext(function()
                done(xpcall(function()
                    assert(opened ~= reader and opened.document.file == sibling_path
                        and UIManager:getTopmostVisibleWidget() == opened, "The second book did not take ownership")
                    assert(not UIManager:isWidgetShown(old_note) and not UIManager:isWidgetShown(preview)
                        and not old_note._book_passage and not pendingPageRequest(preview) and timer_count() == 0,
                        "Switching books left the old preview or its deadline active")
                    stage("page-preview-switch-before")
                    local late_tile = setmetatable({}, {
                        __index = function() error("A callback read an obsolete tile after switching books") end,
                    })
                    local second_page = opened:getCurrentPage()
                    callback(late_tile, batch, true)
                    assert(UIManager:getTopmostVisibleWidget() == opened and opened:getCurrentPage() == second_page
                        and not preview.image and not pendingPageRequest(preview), "Late tile affected the new reader")
                    stage("page-preview-switch-after")
                    print("Book note preview released on switching documents, including a late tile")
                end, debug.traceback))
            end)
        end)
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
        assert(row[3].label_widget.bold, "Save note lost its bold label")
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

        local original = string.rep("A reader returned to the original passage. ", 80) .. "The final sentence."
        annotations[1].text = original
        highlight:showChooseHighlightDialog({ 1, 2 })
        local nav = UIManager:getTopmostVisibleWidget()
        assert(nav.text == annotations[1].note)
        inspect(nav, "note-viewer-first")
        local function check_note_navigation(viewer)
            local buttons = viewer.button_table
            local rows = viewer.buttons_table
            local row = buttons.buttons_layout[#buttons.buttons_layout - #rows + 1]
            local previous = buttons:getButtonById("previous_note")
            local following = buttons:getButtonById("next_note")
            assert(#rows == 1 and #row == 4 and row[1] == previous and row[#row] == following
                and row[2] == buttons:getButtonById("edit_book_note"),
                "Previous and Next must flank the two main actions in a single row")
            assert(viewer.textw.dimen.y + viewer.textw.dimen.h <= viewer.note_context.dimen.y
                and viewer.note_context.dimen.y + viewer.note_context.dimen.h <= buttons.dimen.y,
                "Note text, book context and actions must appear in that order")
            return previous.dimen.x - viewer.frame.dimen.x, following.dimen.x - viewer.frame.dimen.x
        end
        local previous_x, next_x = check_note_navigation(nav)
        local quote = nav.note_context[1][1]
        assert(#quote == 2 and quote[1].text == original and quote[1].line_with_ellipsis
            and quote[2] == nav.passage_button_table, "The preview should contain only the quote and its full-view action")
        local visible_lines = nav.scroll_text_w.text_widget:getVisLineCount()
        annotations[1].text, nav.book_passage = "", ""
        nav:reinit()
        stage("note-viewer-without-passage")
        assert(not nav.note_context and not nav.passage_button_table
            and nav.scroll_text_w.text_widget:getVisLineCount() > visible_lines,
            "An empty passage must leave its space to the note")
        annotations[1].text, nav.book_passage = original, original
        nav:reinit()
        local position = reader.rolling.xpointer
        nav.scroll_text_w:scrollToBottom()
        local scrolled = nav.scroll_text_w.text_widget.virtual_line_num
        tap(assert(nav.button_table:getButtonById("view_note_page")))
        local preview = assert(nav._book_passage)
        assert(preview.page == reader.document:getPageFromXPointer(annotations[1].pos0))
        preview:handleEvent(Event:new("Back"))
        assert(UIManager:getTopmostVisibleWidget() == nav and reader.rolling.xpointer == position
            and nav.scroll_text_w.text_widget.virtual_line_num == scrolled and not nav._book_passage,
            "Closing View page lost the note or reading position")
        nav.scroll_text_w:scrollToTop()
        UIManager:forceRePaint()
        assert(not nav.button_table:getButtonById("remove_book_note"))
        assert(nav.button_table:getButtonById("edit_book_note").label_widget.bold,
            "Edit note lost its bold label")
        tap(nav.titlebar.left_button)
        stage("note-viewer-note-only-actions")
        tap(assert(UIManager:getTopmostVisibleWidget():getButtonById("remove_book_note")))
        local confirmation = UIManager:getTopmostVisibleWidget()
        assert(confirmation.text == "Remove this note?" and UIManager:isWidgetShown(nav))
        stage("note-actions")
        UIManager:close(confirmation)
        assert(UIManager:getTopmostVisibleWidget() == nav)
        local source = assert(nav.passage_button_table:getButtonById("full_book_passage"))
        assert(source.dimen.w >= threshold and source.dimen.h >= threshold)
        local quoteScenario = os.getenv("KINDLE_DESIGN_BASELINE") ~= "1"
            and dofile(os.getenv("KINDLE_QUOTE_SCROLL_SCENARIO"))
        if quoteScenario then
            quoteScenario.checkWindow(function() tap(source) end, nav,
                output .. "/note-full-passage-refresh", source.dimen)
        end
        tap(source)
        local full = UIManager:getTopmostVisibleWidget()
        assert(full.text == original and UIManager:isWidgetShown(nav))
        stage("note-viewer-full-passage")
        local checkQuote = quoteScenario and quoteScenario.check
        if checkQuote then checkQuote(full, full.scroll_text_w) end
        full:onClose()
        assert(UIManager:getTopmostVisibleWidget() == nav)
        phase = "note-next-tap"
        local next_button = assert(nav.button_table:getButtonById("next_note"))
        local previous_button = assert(nav.button_table:getButtonById("previous_note"))
        assert(previous_button.icon == "chevron.left" and next_button.icon == "chevron.right")
        tap(next_button)
        local next_nav = UIManager:getTopmostVisibleWidget()
        assert(next_nav.text == annotations[2].note and not UIManager:isWidgetShown(nav), "Next did not replace viewer")
        inspect(next_nav, "note-viewer-next")
        local short_previous_x, short_next_x = check_note_navigation(next_nav)
        assert(short_previous_x == previous_x and short_next_x == next_x,
            "The arrows moved horizontally when the next note had a shorter passage")
        phase = "note-previous-tap"
        tap(assert(next_nav.button_table:getButtonById("previous_note")), 2)
        assert(UIManager:getTopmostVisibleWidget().text == annotations[1].note, "Previous did not return to first note")
        local returned = UIManager:getTopmostVisibleWidget()
        local page_action = returned._note_buttons[1][2]
        local padding = page_action.label_padding
        page_action.label_padding = math.ceil(screen:getWidth() / 2)
        returned:reinit()
        inspect(returned, "note-viewer-overflow")
        assert(#returned.buttons_table == 1 and #returned.buttons_table[1] == 3)
        tap(returned.titlebar.left_button)
        local overflow = UIManager:getTopmostVisibleWidget()
        assert(overflow:getButtonById("remove_book_note") and overflow:getButtonById("view_note_page"))
        tap(overflow:getButtonById("view_note_page"))
        assert(returned._book_passage)
        returned._book_passage:handleEvent(Event:new("Back"))
        assert(UIManager:getTopmostVisibleWidget() == returned)
        page_action.label_padding = padding
        returned:reinit()
        UIManager:forceRePaint()
        tap(returned.titlebar.left_button)
        tap(assert(UIManager:getTopmostVisibleWidget():getButtonById("remove_book_note")))
        local pending_confirmation = UIManager:getTopmostVisibleWidget()
        assert(pending_confirmation.text == "Remove this note?" and UIManager:isWidgetShown(returned))
        UIManager:close(returned)
        assert(not UIManager:isWidgetShown(pending_confirmation)
            and UIManager:getTopmostVisibleWidget() == reader and #annotations == 2,
            "Closing the note viewer left its confirmation covering the book")

        local bidi = require("ui/bidi")
        bidi.invert()
        highlight:showChooseHighlightDialog({ 1, 2 })
        local mirrored = UIManager:getTopmostVisibleWidget()
        inspect(mirrored, "note-viewer-rtl")
        local rtl_previous = mirrored.button_table:getButtonById("previous_note")
        local rtl_next = mirrored.button_table:getButtonById("next_note")
        assert(rtl_previous.icon == "chevron.right" and rtl_next.icon == "chevron.left"
            and rtl_previous.dimen.x > rtl_next.dimen.x, "RTL did not mirror the note arrows")
        tap(rtl_next)
        local mirrored_next = UIManager:getTopmostVisibleWidget()
        assert(mirrored_next.text == annotations[2].note, "Next did not advance in RTL")
        mirrored_next:onClose()
        bidi.resetInvert()

        bookmark:showBookmarkDetails(1)
        local details = UIManager:getTopmostVisibleWidget()
        assert(TextViewer.new == text_new, "Transient Details constructor escaped")
        inspect(details, "bookmark-details-first")
        local details_quote = details.note_context[1][1]
        assert(#details_quote == 1 and details_quote[1].text == original,
            "Bookmark details must show the quote without metadata")
        tap(assert(details.button_table:getButtonById("full_book_passage")))
        local details_passage = UIManager:getTopmostVisibleWidget()
        assert(details_passage.text == original and UIManager:isWidgetShown(details))
        if checkQuote then checkQuote(details_passage, details_passage.scroll_text_w) end
        details_passage:onClose()
        UIManager:forceRePaint()
        tap(viewer_button(details, 1, 3))
        local next_details = UIManager:getTopmostVisibleWidget()
        assert(next_details ~= details and next_details.buttons_table[1][2].enabled
            and not next_details.buttons_table[1][3].enabled, "Details navigation did not advance")
        inspect(next_details, "bookmark-details-next")
        local edit = viewer_button(next_details, 3, 2)
        assert(edit.label_widget.bold, "Bookmark Details edit lost its bold label")
        tap(edit)
        local editor = assert(find_editor())
        assert(editor:getInputText() == annotations[2].note and editor:isKeyboardVisible(),
            "Edit from Details did not open the correct note")
        inspect(editor, "bookmark-details-editor")
        tap(editor.button_table:getButtonById("close"), 2)
        assert(UIManager:getTopmostVisibleWidget() == next_details and not editor:isKeyboardVisible(),
            "Cancel from Details did not restore the selected note")
        next_details:onClose()
        assert(UIManager:getTopmostVisibleWidget() == reader)

        -- Select All includes rows on pages that Menu has not rendered, so idx may be absent.
        annotations[2].datetime = annotations[1].datetime
        local source = reader.annotation
        local match = source:getMatchFunc()
        assert(match(annotations[1], annotations[2]) and annotations[1].note ~= annotations[2].note)
        local expected = source:getItemIndex(annotations[1]) == 1 and 2 or 1
        local offscreen = require("util").tableDeepCopy(annotations[expected])
        offscreen.text_orig = offscreen.text
        bookmark:onShowBookmark()
        assert(bookmark:getBookmarkItemIndex(offscreen) == expected, "Offscreen note resolved to a different annotation")
        bookmark.bookmark_menu[1].close_callback()

        highlight:deleteHighlight(2)
        highlight:deleteHighlight(1)
        highlight:onHold(nil, { pos = point })
        local ordinary = annotations[assert(highlight:saveHighlightFormatted(false))]
        highlight:clear()
        ordinary.note = "Text stored on an ordinary highlight."
        stage("book-before-highlight-note")
        local mark = assert(highlight:getHighlightVisibleBoxes(1))[1]
        assert(highlight:onTap(nil, { pos = Geom:new{
            x = mark.x + math.floor(mark.w / 2),
            y = mark.y + math.floor(mark.h / 2),
        } }), "Tapping the saved highlight did not open its note")
        local highlight_note = UIManager:getTopmostVisibleWidget()
        local more = assert(highlight_note.titlebar.left_button)
        assert(highlight_note.text == ordinary.note)
        inspect(highlight_note, "note-viewer-highlight")
        assert(more.dimen.w >= threshold and more.dimen.h >= threshold)
        assert(highlight_note.button_table:getButtonById("edit_book_note").label_widget.bold,
            "Edit highlight note lost its bold label")
        tap(more)
        local menu = UIManager:getTopmostVisibleWidget()
        assert(menu:getButtonById("remove_note_text"), "More did not open the highlight note actions")
        stage("note-viewer-highlight-actions")
        local glyph = more.image.dimen
        assert(menu.dimen.x == glyph.x and menu.dimen.y == glyph.y + glyph.h,
            "The note menu is detached from the title-bar icon")
        local edit_highlight = assert(menu:getButtonById("highlight_menu"))
        assert(edit_highlight.text == require("gettext")("Edit highlight…"))
        phase = "note-viewer-native-highlight-menu"
        tap(edit_highlight)
        local stock_menu = assert(highlight_note._highlight_menu)
        assert(stock_menu.name == "edit_highlight_dialog" and UIManager:getTopmostVisibleWidget() == stock_menu)
        stage("note-viewer-native-highlight-menu")
        local frames = assert(io.open(output .. "/notes-highlight-frames.tsv", "w"))
        frames:write("part\tx\ty\tw\th\n")
        for name, rect in pairs({ menu = stock_menu.movable.dimen, note = highlight_note.frame.dimen }) do
            frames:write(("%s\t%d\t%d\t%d\t%d\n"):format(name, rect.x, rect.y, rect.w, rect.h))
        end
        frames:close()
        -- Visual comparison with both surfaces present and only one outline.
        local toolbar_frame = stock_menu.movable[1]
        local outline = toolbar_frame.color
        highlight_note.paintTo = TextViewer.paintTo
        toolbar_frame.color = require("ffi/blitbuffer").COLOR_WHITE
        UIManager:setDirty("all", "partial", highlight_note.frame.dimen)
        stage("note-viewer-highlight-border-only")
        highlight_note.paintTo, toolbar_frame.color = nil, outline
        phase = "note-viewer-returned"
        stock_menu:handleEvent(Event:new("Close"))
        assert(UIManager:getTopmostVisibleWidget() == highlight_note)
        stage("note-viewer-returned")

        local short_note = ordinary.note
        ordinary.note = string.rep(short_note .. "\n", 40)
        highlight_note.text = ordinary.note
        highlight_note:reinit()
        highlight_note.scroll_text_w:scrollToBottom()
        stage("note-viewer-before-scrolled-highlight")
        local line = highlight_note.scroll_text_w.text_widget.virtual_line_num
        assert(line > 1)
        tap(highlight_note.titlebar.left_button)
        tap(UIManager:getTopmostVisibleWidget():getButtonById("highlight_menu"))
        assert(highlight_note._highlight_menu == UIManager:getTopmostVisibleWidget())
        stage("note-viewer-scrolled-highlight-menu")
        UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = time.now(), pos = Geom:new{ x = 1, y = 1 } }))
        assert(UIManager:getTopmostVisibleWidget() == highlight_note and not highlight_note._highlight_menu
            and highlight_note.scroll_text_w.text_widget.virtual_line_num == line,
            "Dismissing Edit highlight lost the note or its scroll position")
        stage("note-viewer-returned-scrolled-highlight")
        ordinary.note, highlight_note.text = short_note, short_note
        highlight_note:reinit()
        UIManager:forceRePaint()
        more = highlight_note.titlebar.left_button

        tap(more)
        tap(UIManager:getTopmostVisibleWidget():getButtonById("highlight_menu"))
        tap(assert(highlight_note._highlight_menu).buttontable.buttons_layout[1][2])
        local style = UIManager:getTopmostVisibleWidget()
        local back_to_highlight
        for _, row in ipairs(style.buttontable.buttons_layout) do
            for _, button in ipairs(row) do
                if button.text == "Highlight menu" then back_to_highlight = button end
            end
        end
        tap(assert(back_to_highlight))
        local reopened = assert(highlight_note._highlight_menu)
        assert(reopened == UIManager:getTopmostVisibleWidget() and reopened ~= stock_menu)
        reopened:onClose()
        assert(UIManager:getTopmostVisibleWidget() == highlight_note)

        tap(more)
        tap(UIManager:getTopmostVisibleWidget():getButtonById("highlight_menu"))
        UIManager:forceRePaint()
        tap(assert(highlight_note._highlight_menu).buttontable.buttons_layout[1][4])
        local native_editor = assert(find_editor())
        assert(native_editor:getInputText() == ordinary.note)
        UIManager:forceRePaint()
        tap(native_editor.button_table:getButtonById("close"), 2)
        assert(UIManager:getTopmostVisibleWidget() == highlight_note and not native_editor:isKeyboardVisible())

        tap(more)
        tap(UIManager:getTopmostVisibleWidget():getButtonById("highlight_menu"))
        tap(assert(highlight_note._highlight_menu).buttontable.buttons_layout[1][5])
        local native_details = UIManager:getTopmostVisibleWidget()
        assert(native_details ~= highlight_note and native_details._kindle_dialog_owner == highlight_note)
        native_details:onClose()
        assert(UIManager:getTopmostVisibleWidget() == highlight_note)

        UIManager:forceRePaint()
        tap(more)
        tap(UIManager:getTopmostVisibleWidget():getButtonById("remove_note_text"))
        local cancel_remove = UIManager:getTopmostVisibleWidget()
        assert(cancel_remove.text == "Remove the note text and keep the highlight?")
        cancel_remove:onClose()
        assert(UIManager:getTopmostVisibleWidget() == highlight_note and highlight_note.text == ordinary.note)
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
        return highlight_note
    end, debug.traceback)
    if not ok then return done(false, err) end
    local note = err
    -- The page preview uses the same asynchronous ReaderThumbnail renderer as Vocabulary.
    local started, preview_or_error = xpcall(function()
        reader.annotation.annotations[1].note = note.text
        UIManager:forceRePaint()
        tap(assert(note.button_table:getButtonById("view_note_page")))
        return assert(note._book_passage)
    end, debug.traceback)
    if not started then return done(false, preview_or_error) end
    local preview = preview_or_error
    local deadline = time.now() + time.s(12)
    local function await_page()
        if preview.image and not pendingPageRequest(preview) then
            local edited = "Updated through the native Highlight menu."
            local ready, reason = xpcall(function()
                stage("note-viewer-page")
                tap(preview.close_button)
                assert(UIManager:getTopmostVisibleWidget() == note and not note._book_passage)
                stage("note-viewer-page-returned")
                tap(note.titlebar.left_button)
                tap(UIManager:getTopmostVisibleWidget():getButtonById("highlight_menu"))
                tap(assert(note._highlight_menu).buttontable.buttons_layout[1][4])
                local editor = assert(find_editor())
                editor:setInputText(edited, true)
                tap(editor.button_table.buttons_layout[1][3])
                UIManager:forceRePaint()
            end, debug.traceback)
            if not ready then return done(false, reason) end
            UIManager:nextTick(function()
                local finished, finish_error = xpcall(function()
                    assert(UIManager:getTopmostVisibleWidget() == note and note.text == edited,
                        "Saving from Highlight menu did not update the same Book note")
                    tap(note.titlebar.left_button)
                    tap(UIManager:getTopmostVisibleWidget():getButtonById("remove_annotation"))
                    local confirmation = UIManager:getTopmostVisibleWidget()
                    tap(confirmation.movable[1][1][3].buttons_layout[1][2])
                    assert(#reader.annotation.annotations == 0 and not UIManager:isWidgetShown(note)
                        and UIManager:getTopmostVisibleWidget() == reader)
                    phase = nil
                    check_details_lifecycle()
                    check_preview_book_switch()
                end, debug.traceback)
                if not finished then done(false, finish_error) end
            end)
            return
        end
        if not pendingPageRequest(preview) or time.now() >= deadline then return done(false, "Book note page failed to render") end
        UIManager:scheduleIn(0.05, await_page)
    end
    await_page()
end
