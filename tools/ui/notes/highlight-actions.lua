local Event = require("ui/event")
local Geom = require("ui/geometry")
local InputDialog = require("ui/widget/inputdialog")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

return function(session, annotations)
    local point, output, screen, threshold = session.point, session.output, session.screen, session.threshold
    local highlight, bookmark, input_new = session.highlight, session.bookmark, session.input_new
    local text_new, get_height, stage = session.text_new, session.get_height, session.stage
    local inspect, tap, find_editor = session.inspect, session.tap, session.find_editor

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
    session.phase = "note-viewer-native-highlight-menu"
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
    session.phase = "note-viewer-returned"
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
end
