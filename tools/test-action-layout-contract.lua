-- Run from the repository root with luajit tools/test-action-layout-contract.lua.
local width, height, dpi, mirrored
local screen = {
    getWidth = function() return width end,
    getHeight = function() return height end,
    getRotationMode = function() return 0 end,
    scaleBySize = function(_, pixels) return pixels end,
}
local container = { extend = function(_, class) return class end }
local native = {
    datastorage = { getDataDir = function() return "addons" end },
    device = { screen = screen, getDeviceScreenDPI = function() return dpi end },
    ["ui/bidi"] = { mirroredUILayout = function() return mirrored end },
    ["ui/geometry"] = { boundingBox = function(boxes) assert(#boxes == 1) return boxes[1] end },
    ["ui/size"] = {
        line = { medium = 2 }, border = { window = 3 }, span = { vertical_default = 5 },
        padding = { small = 4, default = 7, button = 8 },
    },
    ["ui/widget/container/inputcontainer"] = container,
    ["ui/widget/container/widgetcontainer"] = container,
    util = { arrayReverse = function(items)
        for i = 1, math.floor(#items / 2) do
            local j = #items + 1 - i
            items[i], items[j] = items[j], items[i]
        end
    end },
}
local env = setmetatable({
    package = { loaded = {} },
    require = function(name) return native[name] or {} end,
}, { __index = _G })
local function loadSource(path)
    return setfenv(assert(loadfile(path)), env)()
end
function env.dofile(path)
    return loadSource((path:gsub("^addons/patches/kindlehf/", "addons/modules/kindlehf/")))
end
loadSource("addons/patches/2-action-layout.lua")
local Layout = assert(env.package.loaded.kindle_action_layout)
local widgets = "runtime/kindlehf-v2025.10/koreader/frontend/ui/widget/"
local Movable = loadSource(widgets .. "container/movablecontainer.lua")
local Horizontal = loadSource(widgets .. "horizontalgroup.lua")

-- ButtonTable reserves the same two pixels even when it paints the divider white.
local function checkRow(visible)
    local a, b, c = { icon = "a" }, { icon = "b" }, { icon = "c" }
    local row = Layout.iconRows({ a, b, c }, 197, 50, 3, true, visible)[1]
    assert(row[1] == a and row[2] == b and row[3] == c)
    assert(a.width == 64 and b.width == 64 and c.width == 65)
    assert((not a.no_vertical_sep) == visible and (not b.no_vertical_sep) == visible)
    local group = setmetatable({}, { __index = Horizontal })
    local function add(cell)
        function cell:getSize() return { w = self.width, h = 50 } end
        function cell:paintTo(_, x) self.x = x end
        group[#group + 1] = cell
    end
    local left, right = { width = 2 }, { width = 2 }
    add(a)
    add(left)
    add(b)
    add(right)
    add(c)
    assert(group:getSize().w == 197)
    group:paintTo(nil, 0, 0)
    if mirrored then
        assert(c.x == 0 and right.x == 65 and b.x == 67 and left.x == 131 and a.x == 133)
    else
        assert(a.x == 0 and left.x == 64 and b.x == 66 and right.x == 130 and c.x == 132)
    end
end

local box = { w = 197, h = 50 }
local function checkAnchor(anchor, x, y)
    local movable = { dimen = box, anchor = anchor }
    Movable.ensureAnchor(movable, 0, 0)
    assert(movable._moved_offset_x == x and movable._moved_offset_y == y,
        ("Expected %d,%d, got %d,%d"):format(x, y, movable._moved_offset_x, movable._moved_offset_y))
end

-- Two menus can present the same commands differently, even while both are open.
local function checkCompositions()
    local calls = {}
    local function command(id)
        return { id = id, text = id, callback = function() calls[#calls + 1] = id end }
    end
    local items = { command("pin"), command("queue"), command("history"), command("save_definition") }
    items[1].hold_callback = function() calls[#calls + 1] = "options" end
    local measure = Layout.measure
    Layout.measure = function(a, target)
        return target + (a.icon and 0 or 8), target
    end
    local first, w1 = Layout.selectionMenu(items, width, {
        primary = { "queue", "missing", "pin" }, icons = { pin = "star", queue = "clock" },
    })
    local second, w2 = Layout.selectionMenu(items, width, {
        primary = { "history" }, icons = { history = "book" },
    })
    local function check(rows, w)
        local seen, count = {}, 0
        for _, row in ipairs(rows) do
            local total = Layout.menuFrameWidth() + (#row - 1) * native["ui/size"].line.medium
            for _, item in ipairs(row) do
                assert(not seen[item.id] and item.width >= Layout.target())
                seen[item.id], count = true, count + 1
                total = total + item.width
            end
            assert(total == w and w <= width)
        end
        assert(count == #items)
    end
    check(first, w1)
    check(second, w2)
    assert(first[1][1].icon == "clock" and first[1][2].icon == "star")
    assert(first[2][1].text == "history" and not first[2][2].font_bold)
    assert(second[1][1].icon == "book" and second[2][1].text == "pin")
    assert(not second[2][1].icon and not first[1][2].text)
    first[1][2].hold_callback()
    second[2][1].callback()
    first[1][1].callback()
    assert(table.concat(calls, ",") == "options,pin,queue")
    for _, item in ipairs(items) do
        assert(item.text == item.id and not item.icon and not item.width and item.font_bold == nil)
    end
    -- Compatibility belongs to the released preset, not every custom surface.
    local stock = Layout.selectionMenu({command("copy_selection"), command("save_definition"),
        command("lookup_selection"), { icon = "other" }}, width)
    assert(#stock == 2 and #stock[1] == 2 and #stock[2] == 1)
    assert(stock[1][1].icon == "hl.dict" and stock[1][2].icon == "hl.copy")
    assert(stock[2][1].font_bold)
    Layout.measure = measure
end

for _, profile in ipairs({
    { 600, 800, 160, 18, 61, 13 },
    { 1272, 1696, 300, 39, 114, 40 },
    { 1696, 1272, 300, 51, 114, 40 },
}) do
    local margin, target, inset
    width, height, dpi, margin, target, inset = unpack(profile)
    checkCompositions()
    assert(Layout.target() == target and Layout.selectionSideMargin() == margin)
    assert(Layout.dictionaryEditInset(31) == inset and Layout.dictionaryEditInset(120) == 0)
    assert(Layout.selectionAnchor(box, {}, "gesture") == nil)
    for _, rtl in ipairs({ false, true }) do
        mirrored = rtl
        checkRow(true)
        checkRow(false)
        local trigger = { x = rtl and width - 80 or 0, y = 100, w = 80, h = 20 }
        local function edge(gap) return rtl and width - box.w - gap or gap end
        checkAnchor(function() return Layout.selectionAnchor(box, { trigger }, "gesture") end, edge(margin), 124)
        for _, gap in ipairs({ 4, margin, 0 }) do
            local options = { prefer_down = true }
            if gap ~= 4 then options.side_margin = gap end
            local position = Layout.anchor(box, trigger, options)
            local dialog = { movable = {} }
            Layout.attachAt(dialog, position)
            if width == 1696 and gap == margin then
                -- At 51 px the popup center misses the trigger, so main places it beside the button.
                checkAnchor(dialog.movable.anchor, edge(84), 85)
            else
                checkAnchor(dialog.movable.anchor, edge(gap), 124)
            end
        end
        local icon = { x = rtl and width - 72 or 40, y = 60, w = 32, h = 32 }
        local dialog = { movable = { { getSize = function() return box end } } }
        Layout.attachTitleMenu(dialog, { dimen = {}, left_button = { image = { dimen = icon } } })
        checkAnchor(dialog.movable.anchor, edge(40), 92)
    end
end
-- Physical dividers never insert extra focus targets.
local function checkStrip()
    local factory = { new = function(_, fields) return fields end }
    native.kindle_action_layout = Layout
    native["ui/widget/button"] = { extend = function() return factory end }
    native["ui/widget/horizontalgroup"] = factory
    native["ui/widget/linewidget"] = factory
    native["ui/geometry"].new = factory.new
    native["ui/font"] = { getFace = function() return {} end }
    local strip = loadSource("addons/modules/kindlehf/ui/action-strip.lua")
    local selected
    local function choose() selected = "again" end
    local group, buttons = strip.row(197, 50, {
        { "Again", choose, true, detail = "5m" }, { "Remembered", function() selected = "done" end },
    })
    assert(#group == 3 and #buttons == 2 and group[1] == buttons[1] and group[3] == buttons[2])
    assert(group[1].width == 97 and group[3].width == 98 and group[1].height == 50)
    assert(group[2].dimen.w == 2 and group[2].dimen.h == 42 and not group[2].callback)
    assert(group[1].text_font_bold and group[1].detail == "5m" and not group[3].text_font_bold)
    buttons[1].callback()
    assert(selected == "again")
    buttons[2].callback()
    assert(selected == "done")
    local single = strip.row(197, 50, { { "Retry", choose } })
    assert(#single == 1 and single[1].width == 197 and strip.rule(197).dimen.h == 2)
end
checkStrip()
print("Action layout margins, dividers and mirrored placement passed")
