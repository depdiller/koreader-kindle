local dbg = require("dbg")
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local fixture, checkLongCard = ...
local baseline = fixture.baseline
local tapCenter = fixture.controls.tapCenter
local widgetAction = fixture.controls.widgetAction
local dictionary_source_caption = fixture.dictionary_source_caption
local reviewState = fixture.state.reviewState
local vocabularyRow = fixture.state.vocabularyRow
local checkReviewGeometry = fixture.toolbar.checkReviewGeometry

return function(session, words, updated, long_answer, before, after, gap)
    local reader, output = session.reader, session.output
    local start_review = widgetAction(words, "Start review")
    local open = SQ3.open
    local reads = 0
    SQ3.open = function(path, mode)
        if mode == "ro" then
            reads = reads + 1
            if reads == 2 then error("injected read failure for current Review card") end
        end
        return open(path, mode)
    end
    local started, start_err = pcall(start_review.callback)
    SQ3.open = open
    assert(started, start_err)
    local due_ids = { updated[10], vocabularyRow("Postponed Review fixture")[10],
        vocabularyRow("Next Review fixture")[10] }
    assert(table.concat(reviewState(words).queue, ",") == table.concat(due_ids, ","),
        "Review should queue due IDs in order without loading their payloads")
    assert(reviewState(words).index == 1 and not reviewState(words).item and reviewState(words).stats.total == 0)
    widgetAction(words, "Retry").callback()
    local current = assert(reviewState(words).item)
    assert(current.note == long_answer and current.source == updated[7])
    local quote = words.review_quote_widget[1]
    assert(quote.text == before .. "【Reader】" .. after and quote.text_widget:getAllLineCount() > 36,
        "The full excerpt should preserve paragraphs and mark the stored selection only")
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-review-long-excerpt.png")
    local quote_area = quote.dimen
    local function swipeReviewArea(area, direction, revealed)
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "swipe", direction = direction,
            pos = Geom:new{ x = area.x + math.floor(area.w / 2),
                y = area.y + math.floor(area.h / 2) },
            time = time.now(),
        }))
        assert(words._view_mode == "card" and reviewState(words).item == current
            and reviewState(words).revealed == revealed and reviewState(words).stats.total == 0,
            "A swipe changed the Review card, answer state or grade")
    end
    if not baseline then
        local quoteScenario = dofile(os.getenv("KINDLE_QUOTE_SCROLL_SCENARIO"))
        quoteScenario.check(words, quote)
        assert(require("vocab_card")("Reader", words, reader))
        local source_card = UIManager:getTopmostVisibleWidget()
        UIManager:forceRePaint()
        local outer, inner = words._vocab_frame.dimen, source_card.frame.dimen
        assert(inner.x >= outer.x + gap and inner.x + inner.w <= outer.x + outer.w - gap
            and inner.y >= outer.y + gap and inner.y + inner.h <= outer.y + outer.h - gap,
            "The Vocabulary preview frame crowds the Words or Review frame")
        checkLongCard(source_card, long_answer, quote.text, output .. "/vocabulary-card-long-texts")
        source_card:onClose()
        assert(UIManager:getTopmostVisibleWidget() == words)
    end
    swipeReviewArea(quote_area, "south", false)
    UIManager:forceRePaint()
    local refreshes = {}
    local log = dbg.v
    dbg.v = function(self, message, update, ...)
        if message == "triggering refresh" then refreshes[#refreshes + 1] = update end
        return log(self, message, update, ...)
    end
    local scrolled, scroll_error = pcall(function()
        swipeReviewArea(quote_area, "north", false)
        UIManager:forceRePaint()
    end)
    dbg.v = log
    assert(scrolled, scroll_error)
    assert(#refreshes == 1 and refreshes[1].region == quote_area
        and (refreshes[1].mode == "partial" or refreshes[1].mode == "ui"),
        "Scrolling the quote refreshed pixels outside the quote text")
    local refresh_log = assert(io.open(output .. "/vocabulary-review-excerpt-refresh.tsv", "w"))
    refresh_log:write("mode\tx\ty\tw\th\n")
    refresh_log:write(("%s\t%d\t%d\t%d\t%d\n"):format(refreshes[1].mode,
        quote_area.x, quote_area.y, quote_area.w, quote_area.h))
    refresh_log:close()
    local excerpt_line = quote.text_widget.virtual_line_num
    assert(excerpt_line > 1, "The original excerpt did not scroll")
    quote:scrollToRatio(1, false)
    local _, end_ratio = quote.text_widget:getVisibleHeightRatios()
    assert(end_ratio == 1, "The final line of the original excerpt cannot be reached")
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-review-excerpt-end.png")
    local position_before_reveal = quote.text_widget.virtual_line_num
    local quote_text = quote.text
    local quote_top = words.review_quote_widget.dimen.y
    widgetAction(words, "Show answer").callback()
    assert(reviewState(words).item == current, "Showing the answer discarded the current card")
    local review = words.review_answer_widget
    assert(review.text_widget.text == long_answer .. "\n\u{00A0}"
        and review.text_widget.definition_source.text == dictionary_source_caption,
        "The answer scroll area must keep the full definition and then its source")
    UIManager:forceRePaint()
    local revealed_panel = words.review_quote_widget
    local revealed_quote = revealed_panel[1]
    assert(revealed_panel.dimen.y == quote_top and revealed_quote.text == quote_text
        and revealed_quote.text_widget and revealed_quote.text_widget:getVisLineCount() > 1,
        "Revealing the answer should keep the full, multiline excerpt in place")
    assert(revealed_quote.text_widget.virtual_line_num == position_before_reveal,
        "Revealing the answer reset the excerpt scroll position")
    local start_line = review.text_widget.virtual_line_num
    swipeReviewArea(revealed_quote.dimen, "north", true)
    assert(revealed_quote.text_widget.virtual_line_num > position_before_reveal
        and review.text_widget.virtual_line_num == start_line,
        "Swiping the excerpt should scroll only the excerpt")
    revealed_quote:scrollToRatio(1, false)
    local _, revealed_end = revealed_quote.text_widget:getVisibleHeightRatios()
    assert(revealed_end == 1, "The end of the revealed excerpt must be reachable")
    revealed_quote:scrollToRatio(0, false)
    local first_quote_line = revealed_quote.text_widget.virtual_line_num
    for _, direction in ipairs({ "north", "west", "east" }) do
        swipeReviewArea(review.dimen, direction, true)
        assert(vocabularyRow("Reader")[9] == updated[9], "Swipe recorded a grade")
    end
    assert(review.text_widget.virtual_line_num > start_line
        and revealed_quote.text_widget.virtual_line_num == first_quote_line
        and vocabularyRow("Reader")[9] == updated[9],
        "The definition should scroll independently without recording a grade")
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-review-scroll.png")
    review:scrollToRatio(0)
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-review-back.png")
    local source_button = widgetAction(words, "View in book")
    local grades = words.layout[#words.layout]
    assert(#words.layout == 2 and #grades == 2
        and source_button.dimen.x == revealed_panel.dimen.x + revealed_panel.dimen.w
        and source_button.dimen.y < revealed_panel.dimen.y + revealed_panel.dimen.h
        and revealed_panel.dimen.y + revealed_panel.dimen.h <= review.dimen.y
        and grades[1].dimen.y >= review.dimen.y + review.dimen.h,
        "The source arrow must stay beside the quote, with the definition above the grade buttons")
    tapCenter(revealed_quote.dimen)
    local review_passage = assert(words._book_passage, "The revealed quote should open the book")
    review_passage:onClose()
    assert(reviewState(words).item == current and reviewState(words).revealed and not words._book_passage,
        "Closing the book passage changed the revealed card")
    local metrics = assert(io.open(output .. "/vocabulary-review-controls.tsv", "w"))
    metrics:write("label\tx\ty\tw\th\n")
    for _, row in ipairs(words.layout) do
        for _, command in ipairs(row) do
            local box = command.dimen
            metrics:write(string.format("%s\t%d\t%d\t%d\t%d\n", (command.action_label or command.text), box.x, box.y, box.w, box.h))
        end
    end
    metrics:close()
    local minimum = math.ceil(9.6 * (Device:getDeviceScreenDPI() or Device.screen:getDPI()) / 25.4)
    local again, grade = grades[1], grades[2]
    assert(again.text == "Again" and again.detail and grade.text == "Remembered" and grade.detail
        and again.dimen.y == grade.dimen.y and again.dimen.h == grade.dimen.h
        and again.dimen.h >= minimum and math.abs(again.dimen.w - grade.dimen.w) <= 1
        and not again.did_truncation_tweaks and not grade.did_truncation_tweaks,
        "Both ratings need equal targets, visible intervals and readable labels")
    for _, button in ipairs(grades) do
        assert(button.frame.background == Blitbuffer.COLOR_WHITE and button.text_font_bold,
            "Ratings must share the white action style")
        local labels = button.label_container[1]
        assert(not labels[2]:isTruncated() and labels:getSize().h <= button.dimen.h,
            ("%s (%s) does not fit its %d×%d button (labels: %d×%d)"):format(
                button.text, button.detail, button.dimen.w, button.dimen.h, labels:getSize().w, labels:getSize().h))
    end
    checkReviewGeometry(words, output, "review-ratings", 2)
    return grade
end
