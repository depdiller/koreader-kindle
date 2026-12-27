local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local fixture = ...
local tapCenter = fixture.controls.tapCenter
local dictionary_source_caption = fixture.dictionary_source_caption
local assertOnScreen = fixture.lookup.assertOnScreen

return function(source_card, long_answer, expected_excerpt, artifact)
    local quoteScenario = dofile(os.getenv("KINDLE_QUOTE_SCROLL_SCENARIO"))
    local definition = source_card.scroll_text_w
    local excerpt = source_card.source_quote[1]
    UIManager:forceRePaint()
    assertOnScreen(source_card.frame.dimen)
    assertOnScreen(definition.dimen)
    assertOnScreen(excerpt.dimen)
    local source = assert(definition.text_widget.definition_source)
    assert(source.text == dictionary_source_caption and source_card.item.note == long_answer
        and definition.text_widget.text == long_answer .. "\n\u{00A0}" and excerpt.text == expected_excerpt,
        "Both full texts must be available from the first card window")
    assert(definition.text_widget:getVisLineCount() >= 2
        and excerpt.text_widget:getVisLineCount() >= 2
        and definition.dimen.y + definition.dimen.h <= excerpt.dimen.y,
        "The definition and excerpt viewports must both be readable")
    Device.screen:shot(artifact .. ".png")
    quoteScenario.check(source_card, excerpt)
    assert(definition.text_widget.virtual_line_num == 1, "The quote drag moved the definition")
    local area = definition.dimen
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "swipe", direction = "north", time = time.now(),
        pos = Geom:new{ x = area.x + math.floor(area.w / 2), y = area.y + math.floor(area.h / 2) },
    }))
    assert(definition.text_widget.virtual_line_num > 1 and excerpt.text_widget.virtual_line_num == 1,
        "A swipe in the definition did not scroll it independently")
    definition:scrollToBottom()
    excerpt:scrollToBottom()
    UIManager:forceRePaint()
    local definition_line, excerpt_line = definition.text_widget.virtual_line_num, excerpt.text_widget.virtual_line_num
    assert(definition_line + definition.text_widget:getVisLineCount() - 1
            == definition.text_widget:getAllLineCount()
        and excerpt_line + excerpt.text_widget:getVisLineCount() - 1
            == excerpt.text_widget:getAllLineCount(), "Both texts must scroll to their final line")
    local last_row = definition.text_widget:getVisLineCount() - 1
    assert(source.dimen.y >= definition.dimen.y + last_row * definition:getLineHeight(),
        "The source did not scroll into the last definition row")
    Device.screen:shot(artifact .. "-end.png")
    tapCenter(excerpt.dimen)
    local passage = assert(source_card._book_passage, "A long excerpt should open the book with a tap")
    passage:handleEvent(Event:new("Back"))
    assert(UIManager:getTopmostVisibleWidget() == source_card
        and definition.text_widget.virtual_line_num == definition_line
        and excerpt.text_widget.virtual_line_num == excerpt_line,
        "Returning from the book lost the open card or its scroll positions")
    local settings = G_reader_settings:readSetting("textviewer_text_types", {})
    local saved_settings = settings[source_card.text_type]
    source_card.text_font_size = 30
    source_card:reinit()
    settings[source_card.text_type] = saved_settings
    UIManager:forceRePaint()
    assertOnScreen(source_card.frame.dimen)
    assert(source_card.scroll_text_w.text_widget:getVisLineCount() >= 2
        and source_card.source_quote[1].text_widget:getVisLineCount() >= 2,
        "The maximum definition font size hid either of the texts")
end
