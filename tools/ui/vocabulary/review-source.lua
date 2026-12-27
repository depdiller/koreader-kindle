local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Event = require("ui/event")
local Size = require("ui/size")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")

local fixture = ...
local tapCenter = fixture.controls.tapCenter
local viewerAction = fixture.controls.viewerAction
local widgetAction = fixture.controls.widgetAction
local dismissNotification = fixture.lookup.dismissNotification
local withUnavailableSource = fixture.passage.withUnavailableSource
local reviewState = fixture.state.reviewState
local vocabularyRow = fixture.state.vocabularyRow

return function(reader, widget, db_path, output, minimum, encoded)
    local start = widgetAction(widget, "Start review")
    assert(start.dimen.w == widget.item_width and start.dimen.h >= minimum
        and start.frame.bordersize == 0 and start.frame.background == Blitbuffer.COLOR_WHITE and start.text_font_bold
        and start.detail == "1 card due" and not start.did_truncation_tweaks,
        "Words must present a full-width review action with a separate due count")
    start.callback()
    assert(widget._view_mode == "card" and reviewState(widget).queue, "Vocabulary did not enter Review")
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-review-front.png")
    local answer = widgetAction(widget, "Show answer")
    local quote = widget.review_quote_widget
    assert(quote[1].text:find("【Reader】", 1, true) and not quote[1].line_with_ellipsis,
        "A short source excerpt should be complete and highlight the captured selection")
    local source_button = widgetAction(widget, "View in book")
    assert(source_button.dimen.h >= minimum and source_button.frame.background == quote.background
        and source_button.dimen.x == quote.dimen.x + quote.dimen.w
        and source_button.dimen.y < quote.dimen.y + quote.dimen.h
        and source_button.dimen.y + source_button.dimen.h > quote.dimen.y
        and answer.frame.bordersize == 0
        and answer.dimen.y + answer.dimen.h + Size.padding.default == widget[1][1].dimen.y
            + widget[1][1].dimen.h - Size.border.window,
        "Review should put the source arrow next to the quote and anchor Show answer in the footer")
    withUnavailableSource(reader, function()
        local queue, item = reviewState(widget).queue, reviewState(widget).item
        tapCenter(quote.dimen)
        dismissNotification("This passage is no longer available.")
        assert(UIManager:getTopmostVisibleWidget() == widget and not widget._book_passage
            and not source_button.enabled and reviewState(widget).queue == queue and reviewState(widget).item == item)
    end)
    widget:handleEvent(Event:new("Back"))
    widgetAction(widget, "Start review").callback()
    assert(#reviewState(widget).queue == 1 and reviewState(widget).item.word == "Reader")
    widgetAction(widget, "Show answer").callback()
    assert(reviewState(widget).revealed and widgetAction(widget, "Again") and widgetAction(widget, "Remembered")
        and not pcall(widgetAction, widget, "Skip") and not pcall(widgetAction, widget, "Add definition"))
    UIManager:forceRePaint()
    quote = widget.review_quote_widget
    assert(quote[1].text:find("【Reader】", 1, true) and not quote[1].line_with_ellipsis
        and quote.dimen.y + quote.dimen.h <= widget.review_answer_widget.dimen.y,
        "The complete short quote should stay above the revealed definition")
    Device.screen:shot(output .. "/vocabulary-review-short-answer.png")
    widget:handleEvent(Event:new("Back"))
    local notes = require("vocab_notes")
    assert(vocabularyRow("Incomplete definition") and vocabularyRow("Incomplete source")
        and not notes.hasWord("Incomplete definition") and not notes.hasWord("Incomplete source"))
    assert(not require("vocab_card")("Incomplete source", widget, reader))
    local current = assert(notes.getCard("Reader"))
    local raw = assert(vocabularyRow("Incomplete definition"))
    assert(not notes.addWord({ word = "Incomplete definition", note = "Lost source" }))
    assert(not notes.addWord({ word = "New incomplete", note = "Definition", source = "{broken source" }))
    assert(not notes.addWord({ word = "New incomplete", note = "   ", source = current.source }))
    assert(not notes.hasWord("Invalid source position"))
    assert(not notes.addWord({ word = "New incomplete", note = "Definition", source = encoded }))
    assert(not vocabularyRow("New incomplete"))
    assert(notes.addWord({ word = "incomplete definition", note = "New complete definition",
        source = current.source, book_title = current.book_title }))
    local legacy = assert(vocabularyRow("Incomplete definition"))
    local added = assert(vocabularyRow("incomplete definition"))
    assert(added[3] == "New complete definition" and notes.getCardById(raw[10]) == false
        and legacy[8] == raw[8] and legacy[9] == raw[9],
        "Saving a complete definition changed the legacy row or its schedule")
    local db = SQ3.open(db_path)
    db:exec("DELETE FROM vocabulary WHERE word IN ('Incomplete definition', 'incomplete definition')")
    db:close()
    widget:reloadItems()

    withUnavailableSource(reader, function()
        assert(require("vocab_card")("Reader", widget, reader))
        local card = UIManager:getTopmostVisibleWidget()
        assert(not card.source_action and card.quote:find("【Reader】", 1, true),
            "An absent book should retain its saved quote and omit View in book")
        card:onClose()
        widgetAction(widget, "Start review").callback()
        assert(#widget.layout == 1 and widget.review_quote_widget[1].text:find("【Reader】", 1, true),
            "Review offered navigation for a missing book")
        widget:handleEvent(Event:new("Back"))
    end)

    assert(require("vocab_card")("Reader", widget, reader))
    local card = UIManager:getTopmostVisibleWidget()
    local view = viewerAction(card, "View in book")
    UIManager:forceRePaint()
    card.movable:_moveBy(0, 20, true)
    UIManager:forceRePaint()
    local card_y = card.movable.dimen.y
    withUnavailableSource(reader, function()
        view.callback()
        dismissNotification("This passage is no longer available.")
        UIManager:forceRePaint()
        assert(UIManager:getTopmostVisibleWidget() == card and not view.enabled and view.hidden
            and card.movable.dimen.y == card_y and card.quote:find("【Reader】", 1, true),
            "A replacement at the saved path should hide the action and leave the quote in place")
    end, true)
    card:onClose()

    widgetAction(widget, "Start review").callback()
    local original_location = reader.rolling.xpointer
    local reviewed = vocabularyRow("Reader")
    local queue = reviewState(widget).queue
    widgetAction(widget, "View in book")
    tapCenter(widget.review_quote_widget.dimen)
    local passage = assert(widget._book_passage)
    assert(UIManager:getTopmostVisibleWidget() == passage
        and UIManager:isWidgetShown(widget), "Preview closed Review")
    passage:handleEvent(Event:new("Back"))
    assert(UIManager:getTopmostVisibleWidget() == widget and reviewState(widget).queue == queue
        and reviewState(widget).index == 1 and not reviewState(widget).revealed and not widget._book_passage
        and reader.rolling.xpointer == original_location and vocabularyRow("Reader")[9] == reviewed[9],
        "Closing an unfinished preview changed the review or reading position")
    widget:handleEvent(Event:new("Back"))
    return start, answer
end
