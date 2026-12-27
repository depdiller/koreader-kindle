local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")

return function(session, annotations, original, checkQuote)
    local reader, bookmark, text_new, inspect = session.reader, session.bookmark, session.text_new, session.inspect
    local tap, viewer_button, find_editor = session.tap, session.viewer_button, session.find_editor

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
end
