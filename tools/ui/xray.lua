local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local function gesture(name, point)
    UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = point, time = time.now() }))
end

local function tap(widget)
    local box = widget.dimen
    gesture("tap", Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) })
    UIManager:forceRePaint()
end

local function tapRange(widget)
    for _, ranges in pairs(widget.ges_events) do
        for _, range in ipairs(ranges) do
            if range.ges == "tap" and range.range then
                if type(range.range) == "function" then return assert(range.range()) end
                return range.range
            end
        end
    end
    error("No tap range for " .. (widget.text or widget.icon or "X-Ray widget"))
end

local function tapBottomOf(box)
    local screen = Device.screen
    gesture("tap", Geom:new{
        x = box.x + math.floor(box.w / 2),
        y = math.min(box.y + box.h, screen:getHeight()) - 1,
    })
    UIManager:forceRePaint()
end

local function wordAt(text, line_number, from_right)
    local line = assert(text.vertical_string_list[line_number])
    local words = {}
    for offset, word in text.text:sub(line.offset, line.end_offset):gmatch("()(%a+)") do
        words[#words + 1] = { word = word, index = line.offset + offset - 1 }
    end
    local function point(word)
        local x, y = text:_getXYForCharPos(word.index + math.floor(#word.word / 2))
        return Geom:new{ x = text.dimen.x + x, y = text.dimen.y + y + math.floor(text.line_height_px / 2) }
    end
    local index = from_right and #words - 1 or 1
    local first, second = assert(words[index]), assert(words[index + 1])
    local phrase = text.text:sub(first.index, second.index + #second.word - 1)
    return point(first), point(second), first.word, phrase
end

local function selectText(first, last)
    gesture("hold", first)
    if last then gesture("hold_pan", last) end
    gesture("hold_release", last or first)
    UIManager:forceRePaint()
end

local assets = os.getenv("KINDLE_UI_DIR")
if assets then
    assets = assets .. "/"
elseif debug.getinfo(1, "S").source:match("^@[^/]+$") then
    assets = "./"
else
    assets = assert(debug.getinfo(1, "S").source:match("^@(.*/)"))
end
local dir = assets .. "xray/"

local controls = {
    Device = Device,
    Event = Event,
    Geom = Geom,
    UIManager = UIManager,
    gesture = gesture,
    tap = tap,
    tapRange = tapRange,
    tapBottomOf = tapBottomOf,
    wordAt = wordAt,
    selectText = selectText,
}

local checkSelection = assert(loadfile(dir .. "selection.lua"))(controls)
local checkConnections = assert(loadfile(dir .. "connections.lua"))(controls)
local checkRotation = assert(loadfile(dir .. "rotation.lua"))(controls)

local function run(reader, output)
    local screen = Device.screen
    local baseline = os.getenv("KINDLE_DESIGN_BASELINE") == "1"
    local Browser = require("koassistant_xray_browser")
    local _ = require("koassistant_gettext")
    local browser = setmetatable({}, { __index = Browser })
    browser:show({
        type = "fiction",
        current_state = { summary = ("Reader watches the ships cross the narrow harbour. "):rep(75) },
    }, { title = "Fixture", enable_emoji = false, plugin = reader.koassistant }, reader)
    UIManager:forceRePaint()

    local categories = assert(browser.menu)
    assert(categories.item_table[1].text == _("Current State"))
    if not baseline then
        local boundary = categories.item_group[1]
        assert(boundary.entry.separator and boundary.line_color == categories.section_line_color
            and not categories.item_group[2].entry.separator
            and categories.item_group[2].line_color == categories.line_color
            and categories.section_line_color ~= categories.line_color,
            "X-Ray should distinguish the boundary between categories and tools")
    end
    tap(categories.item_group[1])
    local viewer = assert(browser._detail_viewer)
    local inner = viewer.scroll_text_w.text_widget
    local title, dock = viewer.titlebar.dimen, viewer.button_table.dimen
    local close = assert(viewer.titlebar.right_button)
    local settings = assert(viewer.titlebar.left_button)
    local geometry = assert(io.open(output .. "/xray-geometry.tsv", "w"))
    geometry:write("position\tregion\tx\ty\tw\th\n")
    local function record(position, region, box)
        geometry:write(string.format("%s\t%s\t%d\t%d\t%d\t%d\n", position, region, box.x, box.y, box.w, box.h))
    end
    local violations = {}
    local target = math.ceil(9.6 * (Device:getDeviceScreenDPI() or screen:getDPI()) / 25.4)
    local function checkTarget(position, name, box)
        record(position, name, box)
        local width = math.min(box.x + box.w, screen:getWidth()) - math.max(0, box.x)
        local height = math.min(box.y + box.h, screen:getHeight()) - math.max(0, box.y)
        if width < target or height < target then
            violations[#violations + 1] = string.format("%s %s is %d×%d px, need %d",
                position, name, width, height, target)
        end
    end
    local function checkViewerTargets(viewer, position)
        local active_title = viewer.titlebar
        for _, name in ipairs{ "left_button", "right_button" } do
            local button = assert(active_title[name])
            local range = tapRange(button)
            checkTarget(position, name, range)
            assert(range:notIntersectWith(viewer.scroll_text_w.text_widget.dimen),
                "A title button overlaps selectable text")
        end
        for i, row in ipairs(viewer.button_table.buttons_layout) do
            for j, button in ipairs(row) do
                if button ~= active_title.left_button then
                    checkTarget(position, string.format("dock-%d-%d", i, j), tapRange(button))
                end
            end
        end
    end

    local session = {
        browser = browser,
        _ = _,
        output = output,
        screen = screen,
        baseline = baseline,
        record = record,
        violations = violations,
        checkViewerTargets = checkViewerTargets,
        target = target,
        checkTarget = checkTarget,
    }
    checkSelection(reader, viewer, categories, session, {
        inner = inner,
        title = title,
        dock = dock,
        close = close,
        settings = settings,
    })
    checkConnections(reader, session)

    geometry:close()
    assert(#violations == 0, table.concat(violations, "; "))
end

return function(reader, _, output, done)
    -- Keep the ordinary --xray exercise on the normal engine. Use the same
    -- interpreter for the captured viewer and both comparison canvases.
    local jit = require("jit")
    local variant = os.getenv("KINDLE_VARIANT_CASE") == "xray-details"
    local restore = jit.status() and variant
    local screen = Device.screen
    local restore_upload
    if restore then jit.off() jit.flush() end
    local function finish(...)
        if restore_upload then restore_upload() end
        if restore then jit.on() end
        return done(...)
    end
    local function protected(task)
        local ok, err = xpcall(task, debug.traceback)
        if not ok then finish(false, err) end
    end
    local function later(task)
        UIManager:tickAfterNext(protected, task)
    end
    protected(function()
        if variant then
            restore_upload = dofile(assets .. "bb8-upload.lua")(screen)
        end
        run(reader, output)
        checkRotation(reader, output, later, finish)
    end)
end
