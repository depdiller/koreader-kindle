local Event = require("ui/event")
local UIManager = require("ui/uimanager")

return function(session, annotations)
    local reader, output, highlight = session.reader, session.output, session.highlight
    local threshold, screen, stage, inspect = session.threshold, session.screen, session.stage, session.inspect
    local tap = session.tap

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
    session.phase = "note-next-tap"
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
    session.phase = "note-previous-tap"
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
    return original, checkQuote
end
