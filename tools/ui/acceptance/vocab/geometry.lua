local Device = require("device")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local BD = require("ui/bidi")
local BB = require("ffi/blitbuffer")
local Size = require("ui/size")

local screen, controls = ...
local center = controls.center
local gesture = controls.gesture
local override = controls.override
local top = controls.top

local function geometry(button)
    local d = assert(button.dimen)
    assert(d.w > 0 and d.h > 0 and d.x >= 0 and d.y >= 0
        and d.x + d.w <= screen:getWidth() and d.y + d.h <= screen:getHeight())
    return table.concat({d.x, d.y, d.w, d.h}, ",")
end

local function buttons(a, b)
    UIManager:forceRePaint()
    assert(a.dimen:notIntersectWith(b.dimen))
    return geometry(a) .. "/" .. geometry(b)
end

-- Check the painted rule and its white margins on the actual Words/Review window.
local function rule(x, y, w, h)
    for py = y - 1, y + h do
        for px = x - 1, x + w do
            local inside = px >= x and px < x + w and py >= y and py < y + h
            local color = inside and BB.COLOR_GRAY or BB.COLOR_WHITE
            if screen.bb:getPixel(px, py):getColor8().a ~= color.a then
                error(("Wrong Vocabulary separator pixel at %d,%d"):format(px, py))
            end
        end
    end
end

local function checkLabel(button, text, bold, detail)
    local box, label, content = button.dimen, button.label_widget, button.label_container[1]
    assert(button.text == text and button.detail == detail and button.text_font_bold == bold, text)
    assert(button.enabled and not button.did_truncation_tweaks and button.frame.bordersize == 0
        and button.frame.background == BB.COLOR_WHITE, text)
    local size = content:getSize()
    assert(size.w <= button.label_container.dimen.w and size.h <= box.h, text)
    local y = box.y + math.floor((box.h - size.h) / 2)
    local function visible(line, value, color)
        assert(line.text == value and not line:isTruncated() and line.fgcolor == color, value)
        local d = line:getSize()
        local x = box.x + math.floor((box.w - size.w) / 2) + math.floor((size.w - d.w) / 2)
        local left, right = x + d.w, x - 1
        for py = y, y + d.h - 1 do
            for px = x, x + d.w - 1 do
                if screen.bb:getPixel(px, py):getColor8().a < BB.COLOR_GRAY.a then
                    left, right = math.min(left, px), math.max(right, px)
                end
            end
        end
        assert(left < x + d.w / 4 and right >= x + 3 * d.w / 4, "Missing visible text: " .. value)
        y = y + d.h
    end
    visible(label, text, BB.COLOR_BLACK)
    if detail then
        assert(#content == 2 and content[1] == label, text)
        visible(content[2], detail, BB.COLOR_GRAY_6)
    else
        assert(content == label, text)
    end
end

-- Keep real dispatch and feedback, intercept only the final actions (including Delete).
local function checkEdges(view, left, right)
    local hits = {}
    local function press(x, expected)
        hits = {}
        gesture("tap", Geom:new{x = x, y = center(left.dimen).y})
        assert(top() == view and #hits == (expected and 1 or 0) and hits[1] == expected,
            "Unexpected Vocabulary action at x=" .. x)
    end
    local function exercise()
        local a = left.dimen
        press(a.x, left)
        press(a.x + a.w - 1, left)
        if not right then return end
        -- A zero-area tap includes the left button's trailing edge.
        press(a.x + a.w, left)
        for x = a.x + a.w + 1, right.dimen.x - 1 do press(x, nil) end
        press(right.dimen.x, right)
        press(right.dimen.x + right.dimen.w - 1, right)
    end
    override(left, "callback", function() hits[#hits + 1] = left end, function()
        if not right then return exercise() end
        override(right, "callback", function() hits[#hits + 1] = right end, exercise)
    end)
end

local function strip(view, position, specs, edges)
    UIManager:forceRePaint()
    local header = position == "top"
    local row = view.layout[header and 1 or #view.layout]
    assert(top() == view and #row == #specs, specs[1][1])
    local minimum = math.ceil(9.6 * (Device:getDeviceScreenDPI() or screen:getDPI()) / 25.4)
    for i, button in ipairs(row) do
        geometry(button)
        assert(button.dimen.h >= minimum and button.dimen.w >= minimum)
        checkLabel(button, unpack(specs[i]))
    end
    local left, right = row[1], row[2]
    if right and BD.mirroredUILayout() then left, right = right, left end
    local a, b = left.dimen, (right or left).dimen
    local width, line = view.item_width, Size.line.medium
    local inset = screen:scaleBySize(16) + Size.border.window
    assert(a.x == inset + Size.padding.large and b.x + b.w == screen:getWidth() - a.x)
    assert(width == b.x + b.w - a.x)
    if right then
        assert(a.y == b.y and a.h == b.h and math.abs(a.w - b.w) <= 1 and b.x - a.x - a.w == line)
        rule(a.x + a.w, a.y + Size.padding.small, line, a.h - 2 * Size.padding.small)
    end
    if header then
        assert(a.y == inset + view._title_height)
        rule(a.x, a.y + a.h, width, line)
    else
        local bottom = screen:getHeight() - inset - Size.padding.default
        if view._view_mode == "list" and (view._list_pages or 1) > 1 then
            bottom = bottom - view._nav_row_h - Size.padding.default
            rule(a.x, bottom + math.floor((Size.padding.default - line) / 2), width, line)
        end
        assert(a.y + a.h == bottom, specs[1][1])
        rule(a.x, a.y - line, width, line)
    end
    if edges then checkEdges(view, left, right) end
    return row
end

return {
    geometry = geometry,
    buttons = buttons,
    strip = strip,
}
