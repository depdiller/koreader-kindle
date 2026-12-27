local root = assert(arg[1], "Pass the checked KOReader overlay root")
local DPI = 160
local Size = {
    line = { medium = 2 },
    border = { window = 3 },
    padding = { button = 8, buttontable = 5, default = 6 },
    margin = { default = 3 },
}
local native = {
    datastorage = { getDataDir = function() return root end },
    device = { getDeviceScreenDPI = function() return DPI end, display_dpi = DPI, screen = {
        getDPI = function() return DPI end,
        scaleBySize = function(_, pixels) return pixels end,
    } },
    ["ui/size"] = Size,
}
local function loadFromOverlay(path)
    local chunk = assert(loadfile(root .. "/" .. path))
    local env = setmetatable({
        require = function(name) return native[name] or {} end,
        package = { loaded = {} },
    }, { __index = _G })
    function env.dofile(file)
        return setfenv(assert(loadfile(file)), env)()
    end
    setfenv(chunk, env)
    return chunk() or env.package.loaded.kindle_action_layout
end

local Layout = assert(loadFromOverlay("patches/2-action-layout.lua"))
local Grid = assert(loadFromOverlay("plugins/koassistant.koplugin/koassistant_ui/action_grid.lua"))
local target, divider = Layout.target(), Size.line.medium
local frame = 2 * (Size.border.window + Size.padding.button)
assert(target == 61 and Layout.buttonHeight() == 51 and Grid.target(8.5) == 54)

-- Numeric label bounds are specified here. The renderer tests use the actual fonts.
function Layout.measure(action)
    return action.minimum, action.measured_height
end
function Grid.labelWidth(text)
    return tonumber(text)
end
function Layout.wrapLabel(action, lines)
    action.label_lines = lines
    action.height = action.height + 4
    return false
end

local function label(id, width, height)
    return { id = id, text = id, minimum = width, measured_height = height }
end

local function checkBounds(actions, width, fill)
    local pixels = 0
    for i, action in ipairs(actions) do
        assert(action.width >= action.minimum and action.width == math.floor(action.width))
        pixels = pixels + action.width
        if i < #actions then pixels = pixels + divider end
    end
    assert(fill and pixels == width or not fill and pixels <= width)
end

local seen = { fit = 0, icons = 0, labels = 0, quick = 0 }
for _, extra in ipairs({ -1, 0, 1, 2, 15, 16, 29 }) do
    local widths = { 71, 66, 94 }
    local fit_width = widths[1] + widths[2] + widths[3] + 2 * divider + extra
    local left, compact, right = label("left", widths[1], 48), label("compact", widths[2], 53), label("right", widths[3], 51)
    compact.icon = "test"
    local cells = { left, compact, right }
    local result = Layout.fit(cells, fit_width)
    if extra < 0 then
        assert(result == nil, "Oversize cells unexpectedly fit")
    else
        assert(result == cells and left.width == widths[1] + math.floor(extra / 2)
            and compact.width == widths[2] and right.width == widths[3] + math.ceil(extra / 2))
        assert(left.height == 53 and compact.height == 53 and right.height == 53)
        assert(left.no_vertical_sep == true and compact.no_vertical_sep == true)
        checkBounds(cells, fit_width, true)
    end
    print(("fit\t%d\t%s\t%s\t%s"):format(fit_width, tostring(left.width), tostring(compact.width), tostring(right.width)))
    seen.fit = seen.fit + 1
end

for count = 0, 7 do
    for capacity = 1, 5 do
        for offset = -1, 1 do
            local width = capacity * (target + divider) - divider + offset
            local actions = {}
            for i = 1, count do actions[i] = { id = tostring(i), icon = "test", minimum = target, measured_height = 51 } end
            local used, height, columns = Layout.iconRowSize(actions, width)
            assert(columns >= 0 and columns <= count and used >= target)
            if count > 0 then
                local actual_capacity = math.max(1, capacity + math.min(offset, 0))
                local expected_rows = math.ceil(count / actual_capacity)
                assert(height == 51 and columns == math.ceil(count / expected_rows) and used == columns * (target + divider) - divider)
                local rows = Layout.iconRows(actions, used, height, columns, true)
                assert(#rows == expected_rows)
                local index = 0
                for _, row in ipairs(rows) do
                    checkBounds(row, used, true)
                    for _, action in ipairs(row) do
                        index = index + 1
                        assert(action.id == tostring(index) and action.height == 51)
                    end
                end
            else
                assert(columns == 0 and height == 0 and used == target)
            end
            print(("icons\t%d\t%d\t%d\t%d"):format(count, width, used, columns))
            seen.icons = seen.icons + 1
        end
    end
end

local pair_width = 2 * 111 + divider
for _, newline in ipairs({ false, true }) do
    for offset = -1, 1 do
        local first, second = label("first", 73, 52), label("second", 111, 58)
        if newline then second.text = "second\nline" end
        local rows, width = Layout.selectionRows({}, { first, second }, frame + pair_width + offset)
        local pair = offset >= 0 and not newline
        assert(#rows == (pair and 1 or 2) and rows[1][1] == first)
        assert((pair and rows[1][2] or rows[2][1]) == second)
        assert(second.label_lines == (newline and 3 or nil))
        for _, row in ipairs(rows) do checkBounds(row, width - frame, true) end
        print(("labels\t%d\t%s\t%d\t%d\t%d"):format(offset, tostring(newline), #rows, first.width, second.width))
        seen.labels = seen.labels + 1
    end
end

local narrow, wide = 112, 165
for _, threshold in ipairs({ narrow + wide + divider, 2 * wide + divider }) do
    for offset = -1, 1 do
        local max_width = threshold + frame + offset
        local left, right = { id = "short", text = "95" }, { id = "long", text = "159" }
        local rows, width = Grid.layout({ left, right }, max_width, 8.5)
        local paired = max_width >= narrow + wide + divider + frame
        local equal = max_width >= 2 * wide + divider + frame
        assert(#rows == (paired and 1 or 2) and rows[1][1] == left)
        assert((paired and rows[1][2] or rows[2][1]) == right)
        assert(left.height == 44 and right.height == 44 and width <= max_width)
        if paired and not equal then
            assert(left.width == narrow and right.width == wide and width == frame + left.width + right.width + divider)
        else
            assert(left.width == nil and right.width == nil)
        end
        print(("quick\t%d\t%d\t%d\t%s\t%s"):format(max_width, #rows, width, tostring(left.width), tostring(right.width)))
        seen.quick = seen.quick + 1
    end
end
print(("PASSED\t%d\t%d\t%d\t%d"):format(seen.fit, seen.icons, seen.labels, seen.quick))
