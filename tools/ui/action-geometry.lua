local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Pic = require("ffi/pic")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local Geometry = {}

local function rect(widget, x, y)
    local size = widget:getSize()
    return { x = x, y = y, w = size.w, h = size.h }
end

local function saveRect(log, variant, kind, id, box)
    log:write(("%s\t%s\t%s\t%d\t%d\t%d\t%d\n"):format(
        variant, kind, id, box.x, box.y, box.w, box.h))
end

local function withReplacements(use)
    local restores = {}
    local function replace(object, key, value)
        local old = rawget(object, key)
        restores[#restores + 1] = function() object[key] = old end
        object[key] = value
    end
    local ok, err = xpcall(use, debug.traceback, replace)
    for i = #restores, 1, -1 do restores[i]() end
    assert(ok, err)
end

local function centered(content, slot)
    return math.abs(2 * (content.x - slot.x) + content.w - slot.w) <= 1
        and math.abs(2 * (content.y - slot.y) + content.h - slot.h) <= 1
end

local function contained(content, slot)
    return content.x >= slot.x and content.y >= slot.y
        and content.x + content.w <= slot.x + slot.w and content.y + content.h <= slot.y + slot.h
end

local function gray(image, x, y)
    return image:getPixel(x, y):getColor8().a
end

local function checkContentPixels(image, content, slot)
    local expected = Blitbuffer.new(slot.w, slot.h, Blitbuffer.TYPE_BB8)
    expected:fill(Blitbuffer.COLOR_WHITE)
    local size = content:getSize()
    local x = math.floor((slot.w - size.w) / 2)
    local y = math.floor((slot.h - size.h) / 2)
    -- Render the leaves at the contract's coordinates, independently of CenterContainer
    -- and of the Review group's own child layout. The font still determines glyph bearings.
    if content[1] then
        for _, child in ipairs(content) do
            local child_size = child:getSize()
            child:paintTo(expected, x + math.floor((size.w - child_size.w) / 2), y)
            y = y + child_size.h
        end
    else
        content:paintTo(expected, x, y)
    end
    local match = true
    local left, top, right, bottom = slot.w, slot.h, -1, -1
    for j = 0, slot.h - 1 do
        for i = 0, slot.w - 1 do
            local pixel = gray(image, slot.x + i, slot.y + j)
            match = match and pixel == gray(expected, i, j)
            if pixel < 255 then
                left, top = math.min(left, i), math.min(top, j)
                right, bottom = math.max(right, i), math.max(bottom, j)
            end
        end
    end
    expected:free()
    if right >= left then
        return match, { x = slot.x + left, y = slot.y + top, w = right - left + 1, h = bottom - top + 1 }
    end
    return false
end

local function checkLinePixels(image, line, cell)
    for y = cell.y, cell.y + cell.h - 1 do
        local expected = y >= line.y and y < line.y + line.h and 170 or 255
        for x = line.x, line.x + line.w - 1 do
            if gray(image, x, y) ~= expected then return false end
        end
    end
    return true
end

local function checkPaint(output, log, scene, variant, cells, lines, inset, probe)
    local screen = Device.screen
    local width, height = screen:getWidth(), screen:getHeight()
    local viewport = { x = 0, y = 0, w = width, h = height }
    local slots, contents, strips = {}, {}, {}
    local path = ("%s/action-geometry-%s-%s.png"):format(output, scene, variant)
    withReplacements(function(replace)
        for i, cell in ipairs(cells) do
            local slot = cell.button.label_container
            local content = slot[1]
            local paint_slot, paint_content = slot.paintTo, content.paintTo
            replace(slot, "paintTo", function(self, bb, x, y)
                slots[i] = rect(self, x, y)
                paint_slot(self, bb, x, y)
            end)
            replace(content, "paintTo", function(self, bb, x, y)
                contents[i] = rect(self, x, y)
                paint_content(self, bb, x, y)
            end)
            if variant == "text-shift" and i == probe then
                local trace = content.paintTo
                replace(content, "paintTo", function(self, bb, x, y)
                    trace(self, bb, x + 2, y)
                end)
            end
        end
        for i, line in ipairs(lines) do
            local paint = line.paintTo
            replace(line, "paintTo", function(self, bb, x, y)
                -- Observe the rectangle actually sent to the framebuffer, not LineWidget.dimen.
                paint(self, { paintRect = function(_, x0, y0, w, h, color)
                    if variant == "line-shorten" and i == 1 then h = h - 2 end
                    strips[i] = { x = x0, y = y0, w = w, h = h }
                    bb:paintRect(x0, y0, w, h, color)
                end }, x, y)
            end)
        end
        UIManager:setDirty("all", "ui")
        UIManager:forceRePaint()
        screen:shot(path)
    end)

    local failures = {}
    local function check(ok, kind, id)
        if not ok then failures[#failures + 1] = kind .. ":" .. id end
    end
    local shot = Pic.openPNGDocument(path)
    assert(shot.width == width and shot.height == height, "Unexpected action row screenshot size")
    saveRect(log, variant, "viewport", "screen", viewport)
    for i, cell in ipairs(cells) do
        local box, slot, content = cell.button.dimen, assert(slots[i], cell.id), assert(contents[i], cell.id)
        local hitbox = cell.button.ges_events.TapSelectButton[1].range
        local pixels_match, ink = checkContentPixels(shot.image_bb, cell.button.label_container[1], slot)
        saveRect(log, variant, "cell", cell.id, box)
        saveRect(log, variant, "slot", cell.id, slot)
        saveRect(log, variant, "content", cell.id, content)
        saveRect(log, variant, "hitbox", cell.id, hitbox)
        if ink then saveRect(log, variant, "ink", cell.id, ink) end
        assert(contained(box, viewport) and contained(slot, box), "Action row was clipped: " .. cell.id)
        assert(hitbox == box, "Action hitbox did not match its cell: " .. cell.id)
        assert(centered(slot, box), "Action row slot was displaced: " .. cell.id)
        check(contained(content, slot) and centered(content, slot), "trace-content", cell.id)
        check(pixels_match, "png-content", cell.id)
    end
    for i, line in ipairs(lines) do
        local left, right = cells[i].button.dimen, cells[i + 1].button.dimen
        local id = cells[i].id .. "/" .. cells[i + 1].id
        local expected = { x = left.x + left.w, y = left.y + inset,
            w = right.x - left.x - left.w, h = left.h - 2 * inset }
        local actual = assert(strips[i], id)
        assert(left.y == right.y and left.h == right.h and expected.w == line.dimen.w
            and expected.w == Size.line.medium and expected.h > 0, "Invalid action row: " .. id)
        saveRect(log, variant, "divider-expected", id, expected)
        saveRect(log, variant, "divider-painted", id, actual)
        check(actual.x == expected.x and actual.y == expected.y and actual.w == expected.w
            and actual.h == expected.h, "trace-divider", id)
        check(checkLinePixels(shot.image_bb, expected, left), "png-divider", id)
    end
    shot:close()
    log:write(("%s\tchecks\t%s\n"):format(variant, table.concat(failures, ",")))
    return table.concat(failures, ",")
end

local function checkInput(log, cells, device_dpi, probe)
    local calls = {}
    local function trigger(kind, x, y)
        UIManager:sendEvent(Event:new("Gesture", {
            ges = kind, pos = Geom:new{ x = x, y = y }, time = time.now(),
        }))
    end
    local function sample(kind, x, y, expected, variant, mutation)
        calls = {}
        trigger(kind, x, y)
        local actual = table.concat(calls, ",")
        if kind == "hold" then trigger("hold_release", x, y) end
        log:write(("%s\t%s\t%d\t%d\t%s\t%s\n"):format(variant, kind, x, y, expected, actual))
        assert(actual == (mutation or expected), ("Action row %s at (%d,%d) expected [%s], received [%s]"):format(
            kind, x, y, mutation or expected, actual))
    end
    withReplacements(function(replace)
        for _, cell in ipairs(cells) do
            local record = function() calls[#calls + 1] = cell.id end
            replace(cell.button, "callback", record)
            replace(cell.button, "hold_callback", record)
        end
        local minimum = math.ceil(9.6 * device_dpi / 25.4)
        for i, cell in ipairs(cells) do
            local box = cell.button.dimen
            local expected = cell.button.enabled and cell.id or ""
            local middle_x = box.x + math.floor(box.w / 2)
            local middle_y = box.y + math.floor(box.h / 2)
            assert(box.w >= minimum and box.h >= minimum, "Action target too small: " .. cell.id)
            for _, kind in ipairs({ "tap", "hold" }) do
                for _, point in ipairs({
                    { middle_x, middle_y }, { box.x, middle_y }, { box.x + box.w - 1, middle_y },
                    { middle_x, box.y }, { middle_x, box.y + box.h - 1 },
                }) do
                    sample(kind, point[1], point[2], expected, "input")
                end
            end
            if cells[i + 1] then
                local separator = box.x + box.w
                -- KOReader's GestureRange includes the right edge of a Geom.
                sample("tap", separator, middle_y, expected, "input")
                if cells[i + 1].button.dimen.x > separator + 1 then
                    sample("tap", separator + 1, middle_y, "", "input")
                end
            end
        end
        if probe then
            local first, neighbor = cells[1], cells[2]
            local box, next_box = first.button.dimen, neighbor.button.dimen
            local x, y = box.x + box.w, box.y + math.floor(box.h / 2)
            withReplacements(function(change)
                local left = box:copy()
                left.w = left.w - 1
                local right = next_box:copy()
                right.x, right.w = x, next_box.w + next_box.x - x
                change(first.button.ges_events.TapSelectButton[1], "range", left)
                change(neighbor.button.ges_events.TapSelectButton[1], "range", right)
                sample("tap", x, y, first.id, "input-shift", neighbor.id)
            end)
            sample("tap", x, y, first.id, "input-restored")
            withReplacements(function(change)
                change(first.button, "enabled", false)
                change(first.button, "allow_hold_when_disabled", false)
                sample("tap", x - 1, y, "", "input-disabled")
                sample("hold", x - 1, y, "", "input-disabled")
            end)
        end
    end)
end

function Geometry.check(output, scene, row, ids, inset, probe)
    local cells, lines = {}, {}
    assert(#row == 2 * #ids - 1, "Unexpected action row structure: " .. scene)
    for i, id in ipairs(ids) do
        cells[i] = { id = assert(id), button = row[2 * i - 1] }
        lines[i] = row[2 * i]
    end
    local dpi = Device:getDeviceScreenDPI() or Device.screen:getDPI()
    local log = assert(io.open(output .. "/action-geometry-" .. scene .. ".tsv", "w"))
    local ok, err = xpcall(function()
        log:write("ppi\t", dpi, "\n")
        local clean = checkPaint(output, log, scene, "clean", cells, lines, inset)
        assert(clean == "", scene .. ": " .. clean)
        if probe then
            local id = cells[probe].id
            local line = cells[1].id .. "/" .. cells[2].id
            local shifted = checkPaint(output, log, scene, "text-shift", cells, lines, inset, probe)
            assert(shifted == "trace-content:" .. id .. ",png-content:" .. id,
                "Text mutation did not fail only the intended checks: " .. shifted)
            local shortened = checkPaint(output, log, scene, "line-shorten", cells, lines, inset)
            assert(shortened == "trace-divider:" .. line .. ",png-divider:" .. line,
                "Line mutation did not fail only the intended checks: " .. shortened)
            local restored = checkPaint(output, log, scene, "restored", cells, lines, inset)
            assert(restored == "", scene .. " after restoring mutations: " .. restored)
        end
        checkInput(log, cells, dpi, probe)
    end, debug.traceback)
    log:close()
    assert(ok, err)
end

return Geometry
