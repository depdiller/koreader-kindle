local scenarioDir = assert(os.getenv("KINDLE_UI_DIR")) .. "/action-geometry/"
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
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

local checkPaint = assert(loadfile(scenarioDir .. "paint.lua")){
    rect = rect, saveRect = saveRect, withReplacements = withReplacements,
}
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
