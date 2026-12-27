local Device = require("device")
local Size = require("ui/size")
local BD = require("ui/bidi")
local RenderText = require("ui/rendertext")
local TitleBar = require("ui/widget/titlebar")

local session = ...
local geography = session.geography
local headers = session.headers
local screen = session.screen

local function menuToTitle(header)
    local icon = header.left_button.image.dimen
    local heading = header.heading
    if BD.mirroredUILayout() then
        return icon.x - (heading.dimen.x + heading.dimen.w - heading._padding_right)
    end
    return heading.dimen.x + heading._padding_left - (icon.x + icon.w)
end

local function registerCard(card, name)
    local area = card.frame.dimen
    assert(area.x >= 0 and area.y >= 0 and area.x + area.w <= screen:getWidth()
        and area.y + area.h <= screen:getHeight(), "Card extends off screen")
    geography:write(("%s\t%d\t%d\t%d\t%d\n"):format(name, area.x, area.y, area.w, area.h))
    local header = card.titlebar
    local menu_to_title = menuToTitle(header)
    assert(menu_to_title == TitleBar.title_h_padding, "Card menu-to-title gap must match Dictionary")
    local menu, close = header.left_button.dimen, header.right_button.dimen
    local controls = { menu, close }
    if card.previous_card then
        controls = { menu, card.previous_card.dimen, card.next_card.dimen, close }
    end
    local dpi = Device:getDeviceScreenDPI() or screen:getDPI()
    local minimum = math.ceil(dpi * 9.6 / 25.4)
    local edge = Size.padding.default
    local right = area.x + Size.border.window + edge
    local top_edge = area.y + Size.border.window
    local bottom_edge = top_edge + header:getSize().h
    for _, box in ipairs(controls) do
        assert(box.w >= minimum and box.h >= minimum, "Card header touch target is too small")
        assert(box.x >= right and box.x + box.w <= area.x + area.w - Size.border.window - edge,
            "Card header touch targets overlap or reach the edge")
        assert(box.y - top_edge >= edge and bottom_edge - (box.y + box.h) >= edge,
            "Card header touch target overlaps the border")
        right = box.x + box.w
    end
    local schedule = card.schedule_widget
    local inline = header.labels[3] ~= nil
    local baseline_delta, space_above_edit
    if inline then
        local title = header.title_widget
        local slot = header.labels[3]
        assert(slot[1] == schedule and header.labels.align == "top")
        baseline_delta = slot.padding_top + schedule:getBaseline() - title:getBaseline()
        assert(baseline_delta == 0, "Review time and headword must share a baseline")
    else
        local dock = card.button_table.dimen
        local box = schedule.dimen
        local inset = card.text_padding + card.text_margin + Size.border.window
        space_above_edit = dock.y - (box.y + box.h)
        assert(space_above_edit == edge and schedule.alignment == "right" and schedule.alignment_strict
            and box.x + box.w == area.x + area.w - inset,
            "Review time should sit against the right text margin directly above Edit definition")
    end
    local body, dock = card.scroll_text_w.dimen, card.button_table.dimen
    assert(body.y >= bottom_edge and body.y + body.h <= dock.y, "Definition overlaps the header or dock")
    local previous_to_count, count_to_next, next_to_close
    local arrow_gap = card.next_card and controls[3].x - controls[2].x - controls[2].w or 0
    local close_gap = card.next_card and close.x - controls[3].x - controls[3].w or 0
    if card.next_card then
        assert(close_gap == 2,
            "The next arrow and Close should be separated by a touch gap")
        local page_label = header.page_label
        local page = page_label[1]
        local ink = RenderText:sizeUtf8Text(0, nil, page.face, page.text)
        local baseline = page_label.dimen.y + page_label.padding_top + page:getBaseline()
        local ink_center_y = baseline + (ink.y_bottom - ink.y_top) / 2
        local previous_icon = card.previous_card.image.dimen
        local next_icon = card.next_card.image.dimen
        local close_icon = header.right_button.image.dimen
        previous_to_count = page_label.dimen.x - previous_icon.x - previous_icon.w
        count_to_next = next_icon.x - page_label.dimen.x - page_label.dimen.w
        next_to_close = close_icon.x - next_icon.x - next_icon.w
        assert(previous_to_count >= edge - 1 and count_to_next >= edge - 1
            and math.abs(previous_to_count - count_to_next) <= 1,
            "The arrow icons and counter should have equal, compact spacing")
        if card.navigation.index == card.navigation.count or card.navigation.count < 10 then
            assert(math.max(previous_to_count, count_to_next) <= edge + 2,
                "The full-width counter must sit close to both arrow icons")
        end
        assert(next_to_close >= edge and next_to_close <= math.ceil((close.w - close_icon.w) / 2) + close_gap,
            "The next arrow icon should stay close to Close")
        local arrows_center_y = previous_icon.y + previous_icon.h / 2
        local label_center_x = page_label.dimen.x + page_label.dimen.w / 2
        local arrows_center_x = (previous_icon.x + previous_icon.w + next_icon.x) / 2
        assert(math.abs(ink_center_y - arrows_center_y) <= 1 and math.abs(label_center_x - arrows_center_x) <= 1,
            "The page count should be centered between the arrows on both axes")
        assert(card.next_card.width == header.right_button.width,
            "The pagination arrows and Close should use the same icon scale")
    end
    headers:write(("%s\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%s\t%d\t%s\t%s\t%s\t%s\t%s\t%d\n"):format(
        name, dpi, header:getSize().h, close.w, close.h, menu.x - area.x - Size.border.window,
        menu.y - top_edge, arrow_gap, close_gap, inline and "inline" or "above_edit", card.scroll_text_w.dimen.h,
        baseline_delta or "", space_above_edit or "", previous_to_count or "", count_to_next or "",
        next_to_close or "", menu_to_title))
    return inline
end

local function assertSameFrame(card, reference)
    local frame = card.frame.dimen
    assert(frame.x == reference.x and frame.y == reference.y and frame.w == reference.w and frame.h == reference.h,
        ("Expected card at %s, got %s"):format(tostring(reference), tostring(frame)))
end

local function assertVerticallyCentered(card, parent)
    local frame = card.frame.dimen
    local y = parent and parent.y or 0
    local h = parent and parent.h or screen:getHeight()
    local top_edge = math.max(0, math.min(y + math.floor((h - frame.h) / 2), screen:getHeight() - frame.h))
    assert(frame.y == top_edge, "Card should open centered")
end

return {
    menuToTitle = menuToTitle,
    registerCard = registerCard,
    assertSameFrame = assertSameFrame,
    assertVerticallyCentered = assertVerticallyCentered,
}
