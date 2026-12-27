local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local session = ...
local findCard = session.cards.findCard
local turnCard = session.cards.turnCard
local gesture = session.gestures.gesture
local shot = session.gestures.shot
local top = session.gestures.top
local notes = session.notes
local output = session.output
local reader = session.reader
local screen = session.screen

return function(long, selection, single_frame)
    local pending = ("Travel over a distance. Leave one place and arrive somewhere else.\n"
        .. "\u{A0}\n"):rep(55)
        .. "End of the new definition."
    package.loaded.vocab_selection("went", pending, reader, selection, {
        owner = long, definition_kind = "ai", definition_word = "go",
    })
    local both = findCard(top(), "A long reference article")
    shot(output, "went-two-long-definitions")
    local saved_scroll, new_scroll = both.scroll_text_w, both.new_definition_scroll
    assert(saved_scroll.text_widget.text == both.item.note
        and new_scroll.text_widget.text == pending, "Comparison should show just the two definitions")
    assert(saved_scroll.v_scroll_bar.enable and new_scroll.v_scroll_bar.enable
        and math.abs(saved_scroll.dimen.h - new_scroll.dimen.h) <= saved_scroll:getLineHeight(),
        "Long definitions should share the comparison viewport")
    local frame, dock = both.frame.dimen:copy(), both.button_table.dimen
    assert(frame.h > single_frame.h and frame.y >= 0 and frame.y + frame.h <= screen:getHeight()
        and both.button_table:getButtonById("replace_card")
        and both.button_table:getButtonById("add_new_card"), "The comparison should expand and keep its actions")
    assert(saved_scroll.dimen.y + saved_scroll.dimen.h < new_scroll.dimen.y
        and new_scroll.dimen.y + new_scroll.dimen.h <= dock.y, "Comparison sections should fit above the actions")
    local function scrollPoint(scroll)
        local box = scroll.dimen
        return Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) }
    end
    local function swipe(scroll, direction, position)
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "swipe", direction = direction, distance = 40, time = time.now(),
            pos = position or scrollPoint(scroll),
        }))
    end
    local function ratioFor(box, line)
        return (line - 1 + box:getVisLineCount() / 2 + 0.25) / box:getAllLineCount()
    end
    local function containsPosition(scroll, position)
        local box = scroll.text_widget
        local lines = box.vertical_string_list
        local next_page = lines[box.virtual_line_num + box:getVisLineCount()]
        return lines[box.virtual_line_num].offset <= position
            and (not next_page or position < next_page.offset)
    end
    session.stage = "went-comparison-gestures"
    local lower = Geom:new{ x = new_scroll.dimen.x - 2, y = scrollPoint(new_scroll).y }
    gesture("touch", lower)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "pan", direction = "west", distance = 30, relative = { x = -30, y = 0 },
        pos = lower, time = time.now(),
    }))
    swipe(new_scroll, "west", lower)
    UIManager:forceRePaint()
    assert(both.frame.dimen.x == frame.x and both.frame.dimen.y == frame.y
        and new_scroll.v_scroll_bar.low > 0 and saved_scroll.v_scroll_bar.low == 0,
        "Paging the new definition moved the comparison or the saved definition")
    swipe(new_scroll, "east", lower)
    assert(new_scroll.v_scroll_bar.low == 0 and saved_scroll.v_scroll_bar.low == 0,
        "Paging backwards should return to the same start across blank lines")
    swipe(new_scroll, "north")
    local new_position = new_scroll.v_scroll_bar.low
    swipe(saved_scroll, "west")
    assert(saved_scroll.v_scroll_bar.low > 0 and new_scroll.v_scroll_bar.low == new_position,
        "Paging the saved definition moved the new definition")
    local saved_position = saved_scroll.v_scroll_bar.low
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "pan_release", from_mousewheel = true, relative = { x = 0, y = -1 },
        pos = lower, time = time.now(),
    }))
    assert(new_scroll.v_scroll_bar.low > new_position and saved_scroll.v_scroll_bar.low == saved_position,
        "The wheel should scroll the definition under the pointer")

    session.stage = "went-comparison-whitespace"
    local incoming = new_scroll.text_widget
    local bar = new_scroll.v_scroll_bar.touch_dimen
    local bar_middle = Geom:new{ x = bar.x + math.floor(bar.w / 2), y = bar.y + math.floor(bar.h / 2) }
    gesture("touch", bar_middle)
    gesture("hold_pan", bar_middle)
    UIManager:forceRePaint()
    assert(new_scroll.v_scroll_bar.low > 0.3 and new_scroll.v_scroll_bar.high < 0.7
        and saved_scroll.v_scroll_bar.low == saved_position
        and both.frame.dimen.x == frame.x and both.frame.dimen.y == frame.y,
        "Dragging the scrollbar should change only the new definition")
    local blank_line
    for i, line in ipairs(incoming.vertical_string_list) do
        if line.end_offset and line.end_offset >= line.offset
            and incoming._xtext:getText(line.offset, line.end_offset) == "\u{A0}" then
            blank_line = i
            break
        end
    end
    assert(blank_line and blank_line > 1, "The fixture should keep its non-breaking space")
    local ratio = ratioFor(incoming, blank_line)
    new_scroll:scrollToRatio(ratio, false)
    assert(incoming.virtual_line_num == blank_line + 1 and saved_scroll.v_scroll_bar.low == saved_position,
        "Unicode whitespace should not add padding at the top of a section")
    shot(output, "went-comparison-paragraph-break")
    new_scroll:scrollToRatio(ratioFor(incoming, blank_line + 2), false)
    new_scroll:scrollToRatio(ratio, false)
    assert(incoming.virtual_line_num == blank_line + 1, "The gap should stay trimmed when scrolling back")
    new_scroll:scrollToRatio(ratioFor(incoming, blank_line - 1), false)
    assert(incoming.virtual_line_num == blank_line - 1, "The blank line should not delay backward scrolling")

    session.stage = "went-comparison-reflow"
    local target_line = blank_line + 1
    new_scroll:scrollToRatio(ratioFor(incoming, target_line), false)
    local new_anchor = incoming.vertical_string_list[target_line].offset
    local saved_anchor = saved_scroll.comparison_position
    local function changeTextSetting(label)
        both:onShowMenu()
        local menu = top()
        for _, row in ipairs(menu.buttons) do
            if row[1].text == label then
                row[1].callback()
                if top() == menu then UIManager:close(menu) end
                return
            end
        end
        error("Missing comparison text setting " .. label)
    end
    for _, label in ipairs{ "Justify", "Monospace font", "Monospace font", "Justify" } do
        changeTextSetting(label)
        saved_scroll, new_scroll = both.scroll_text_w, both.new_definition_scroll
        assert(saved_scroll.comparison_position == saved_anchor
            and new_scroll.comparison_position == new_anchor and containsPosition(new_scroll, new_anchor),
            "Reflow should preserve the reading position in both definitions")
    end
    both:onShowMenu()
    top():getButtonById("font_size").callback()
    local editor = top()
    local original_size = editor.value
    UIManager:forceRePaint()
    session.stage = "went-comparison-font-resize"
    editor.value = original_size < 30 and original_size + 1 or original_size - 1
    editor.callback(editor)
    UIManager:forceRePaint()
    assert(both.scroll_text_w.comparison_position == saved_anchor
        and both.new_definition_scroll.comparison_position == new_anchor
        and containsPosition(both.new_definition_scroll, new_anchor),
        "Font size should preserve the reading position in both definitions")
    editor.value = original_size
    editor.callback(editor)
    UIManager:close(editor)

    session.stage = "went-comparison-switch-card"
    local step = both.next_card.enabled and "next_card" or "previous_card"
    local long_saved_lines = both.new_definition_scroll.text_widget:getVisLineCount()
    local other = turnCard(both, step)
    local short_saved_lines = other.new_definition_scroll.text_widget:getVisLineCount()
    assert(not other.item.note:find("A long reference article", 1, true)
        and other.new_definition_scroll.comparison_position == new_anchor
        and containsPosition(other.new_definition_scroll, new_anchor),
        "Changing the saved card should keep the same part of the new definition visible")
    both = turnCard(other, step == "next_card" and "previous_card" or "next_card")
    saved_scroll, new_scroll = both.scroll_text_w, both.new_definition_scroll
    assert(saved_scroll.v_scroll_bar.low == 0 and new_scroll.comparison_position == new_anchor
        and containsPosition(new_scroll, new_anchor),
        "Returning to the saved card should leave the new definition at its reading position")
    session.stage = nil
    new_scroll:scrollToBottom()
    saved_scroll:scrollToBottom()
    shot(output, "went-two-long-definitions-end")
    assert(new_scroll.v_scroll_bar.high == 1 and saved_scroll.v_scroll_bar.high == 1)
    local saved_heading, new_heading = both.frame[1][2].dimen, both.frame[1][5].dimen
    local saved_text, new_text = saved_scroll.text_widget, new_scroll.text_widget
    assert(saved_text.dimen.y - saved_heading.y - saved_heading.h
        == new_text.dimen.y - new_heading.y - new_heading.h,
        "Both headings should have the same space before the first visible line")
    for _, textbox in ipairs{ saved_text, new_text } do
        local line = textbox.vertical_string_list[textbox.virtual_line_num]
        assert(line.end_offset and line.end_offset >= line.offset, "A section should start with text on its last page")
    end
    both:onClose()
    assert(top() == long and #notes.getCards("went") == 2, "Cancel should leave both saved cards untouched")
    package.loaded.vocab_selection("went", "To travel.", reader, selection, {
        owner = long, definition_kind = "ai", definition_word = "go",
    })
    local mixed = findCard(top(), "A long reference article")
    shot(output, "went-long-saved-short-new")
    assert(mixed.scroll_text_w.v_scroll_bar.enable and not mixed.new_definition_scroll.v_scroll_bar.enable
        and mixed.scroll_text_w.dimen.h > mixed.new_definition_scroll.dimen.h,
        "The saved definition should get the remaining space when the new one is short")
    mixed:onClose()
    assert(top() == long)

    session.stage = "went-comparison-fit-round-trip"
    local medium_lines = math.min(long_saved_lines + 2, short_saved_lines)
    assert(medium_lines > long_saved_lines)
    local medium = ("Travel.\n"):rep(medium_lines - 1) .. "Arrival."
    package.loaded.vocab_selection("went", medium, reader, selection, { owner = long })
    local needs_scroll = findCard(top(), "A long reference article")
    assert(needs_scroll.new_definition_scroll.v_scroll_bar.enable)
    needs_scroll.new_definition_scroll:scrollToBottom()
    local anchor = needs_scroll.new_definition_scroll.comparison_position
    local arrow = needs_scroll.next_card.enabled and "next_card" or "previous_card"
    local fits = turnCard(needs_scroll, arrow)
    assert(anchor > 1 and not fits.new_definition_scroll.v_scroll_bar.enable
        and fits.new_definition_scroll.comparison_position == anchor)
    needs_scroll = turnCard(fits, arrow == "next_card" and "previous_card" or "next_card")
    assert(needs_scroll.new_definition_scroll.comparison_position == anchor
        and needs_scroll.new_definition_scroll.v_scroll_bar.high == 1
        and containsPosition(needs_scroll.new_definition_scroll, anchor),
        "A card where the new definition fits should not reset its reading position")
    needs_scroll:onClose()
    session.stage = nil
    assert(top() == long)
end
