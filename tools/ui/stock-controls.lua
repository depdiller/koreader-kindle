local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local ButtonDialog = require("ui/widget/buttondialog")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Event = require("ui/event")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local time = require("ui/time")

local Control = {}
local screen = Device.screen

local function gesture(kind, box, x)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = kind, pos = Geom:new{ x = box.x + x, y = box.y + math.floor(box.h / 2) }, time = time.now(),
    }))
end

local function saveRect(log, kind, id, box)
    log:write(("%s\t%s\t%d\t%d\t%d\t%d\n"):format(kind, id, box.x, box.y, box.w, box.h))
end

local function shot(output, name)
    UIManager:forceRePaint()
    screen:shot(output .. "/" .. name .. ".png")
end

local function nativeFixture(calls)
    local function spec(id, text, enabled)
        return {
            id = id, text = text, enabled = enabled ~= false,
            callback = function() calls[#calls + 1] = "tap:" .. id end,
            hold_callback = function() calls[#calls + 1] = "hold:" .. id end,
        }
    end
    local width = math.floor(math.min(screen:getWidth(), screen:getHeight()) * 0.8)
    local standalone = spec("start", "Start aligned")
    standalone.align, standalone.width = "left", math.floor(width / 2)
    local button = Button:new(standalone)
    local wrapped = spec("wrap", "A reasonably long native button label")
    wrapped.width = math.floor(width / 3)
    local grid = ButtonTable:new{
        width = width, zero_sep = true,
        buttons = {
            { spec("disabled", "Disabled", false), spec("enabled", "Enabled") },
            { wrapped, spec("neighbor", "Next") },
        },
    }
    local scene = FrameContainer:new{
        padding = 0, bordersize = 0, background = Blitbuffer.COLOR_WHITE, covers_fullscreen = true,
        CenterContainer:new{
            dimen = Geom:new{ w = screen:getWidth(), h = screen:getHeight() },
            VerticalGroup:new{ align = "center", button, grid },
        },
    }
    UIManager:show(scene)
    local buttons = { { id = "start", widget = button } }
    for _, id in ipairs({ "disabled", "enabled", "wrap", "neighbor" }) do
        buttons[#buttons + 1] = { id = id, widget = assert(grid:getButtonById(id)) }
    end
    local label = buttons[4].widget.label_widget
    assert(label.getAllLineCount and label:getAllLineCount() > 1, "Native wrapping fixture is no longer multiline")
    return scene, buttons
end

function Control.native(output, mutation)
    local calls = {}
    local scene, buttons = nativeFixture(calls)
    local name = "native-controls" .. (mutation and "-shift" or "")
    local log = assert(io.open(output .. "/" .. name .. ".tsv", "w"))
    local renders, restore = {}, {}
    for _, entry in ipairs(buttons) do
        local label = entry.widget.label_widget
        local paint, own_paint = label.paintTo, rawget(label, "paintTo")
        label.paintTo = function(self, bb, x, y)
            if mutation and entry.id == "start" then x = x + 2 end
            local size = self:getSize()
            renders[entry.id] = { x = x, y = y, w = size.w, h = size.h }
            return paint(self, bb, x, y)
        end
        restore[#restore + 1] = function() label.paintTo = own_paint end
    end
    local ok, err = xpcall(function()
        shot(output, name)
        for _, entry in ipairs(buttons) do
            local button = entry.widget
            saveRect(log, "cell", entry.id, button.dimen)
            saveRect(log, "paint", entry.id, assert(renders[entry.id], entry.id))
        end
    end, debug.traceback)
    for _, reset in ipairs(restore) do reset() end
    log:close()
    assert(ok, err)

    local input = assert(io.open(output .. "/" .. name .. "-input.tsv", "w"))
    for _, entry in ipairs(buttons) do
        local box = entry.widget.dimen
        for _, kind in ipairs({ "tap", "hold" }) do
            local before = #calls
            local x = kind == "tap" and box.w - 1 or 0
            gesture(kind, box, x)
            local seen = table.concat(calls, ",", before + 1)
            local expected = entry.id ~= "disabled" and kind .. ":" .. entry.id or ""
            input:write(("%s\t%s\t%d\t%d\t%s\n"):format(kind, entry.id, box.x + x,
                box.y + math.floor(box.h / 2), seen))
            assert(seen == expected, "Native button input mismatch: " .. kind .. " " .. entry.id .. " → " .. seen)
        end
    end
    input:close()
    UIManager:close(scene)
end

local function assistantSpecs(labels, calls)
    local specs = {}
    for i, label in ipairs(labels) do
        specs[i] = { id = tostring(i), text = label, callback = function() calls[#calls + 1] = i end }
    end
    return specs
end

local function checkAssistantGrid(grid, font_size)
    local labels = { "Short", "Detailed model name" }
    local function minimum(label)
        return math.max(screen:scaleBySize(112), grid.labelWidth(label, false, nil, font_size) + 2 * Size.margin.default)
    end
    local frame = 2 * (Size.border.window + Size.padding.button)
    local left, right = minimum(labels[1]), minimum(labels[2])
    assert(right > left, "Assistant comparison requires asymmetric labels")
    local threshold = left + right + Size.line.medium + frame
    local rows, width = grid.layout(assistantSpecs(labels, {}), threshold, 8.5, font_size)
    assert(#rows == 1 and #rows[1] == 2 and rows[1][1].id == "1" and rows[1][2].id == "2")
    assert(width == threshold and rows[1][1].width == left and rows[1][2].width == right,
        "Asymmetric grid did not use both measured column widths")
    local wrapped = grid.layout(assistantSpecs(labels, {}), threshold - 1, 8.5, font_size)
    assert(#wrapped == 2 and #wrapped[1] == 1 and #wrapped[2] == 1
        and wrapped[1][1].id == "1" and wrapped[2][1].id == "2", "Grid did not wrap just below its threshold")
    return threshold
end

local function checkAssistantPanel(output, grid, menus, panel, font_size, log)
    local threshold = checkAssistantGrid(grid, font_size)
    local labels, calls = { "Short", "Detailed model name" }, {}
    for i = 3, 32 do labels[i] = "Command " .. i end
    local max_width = math.floor(math.min(screen:getWidth(), screen:getHeight()) * 0.9)
    local rows, width = grid.layout(assistantSpecs(labels, calls), max_width, 8.5, font_size)
    local dialog = ButtonDialog:new{ title = panel, buttons = rows, width = width, rows_per_page = 4 }
    UIManager:show(dialog)
    local slug = panel:lower():gsub(" ", "-")
    shot(output, "standalone-" .. slug .. "-first")
    local paging = assert(dialog.cropping_widget, "The standalone panel no longer scrolls")
    local dpi = Device.display_dpi or screen:getDPI()
    local minimum = math.ceil(8.5 * dpi / 25.4)
    local ordered = 0
    for _, row in ipairs(rows) do
        for _, item in ipairs(row) do
            ordered = ordered + 1
            local button = assert(dialog:getButtonById(item.id))
            assert(item.id == tostring(ordered) and button.text == labels[ordered], "Assistant command order changed")
            assert(button.dimen.h >= minimum and button.dimen.w >= minimum and not button.did_truncation_tweaks,
                "Standalone command is clipped or too small: " .. button.text)
        end
    end
    local first = assert(dialog:getButtonById("1"))
    local viewport = paging.dimen
    -- ScrollableContainer excludes its own border from point intersection.
    local left = math.max(first.dimen.x, viewport.x + 1)
    assert(left < first.dimen.x + first.dimen.w, "The first standalone command lost its hit area")
    gesture("tap", first.dimen, left - first.dimen.x)
    assert(#calls == 1 and calls[1] == 1, "The first standalone command was not reachable: " .. table.concat(calls, ","))
    local menu = ButtonDialog:new{ buttons = { { { text = "Local menu item", callback = function() end } } } }
    menus.show(dialog, menu, first.dimen, { prefer_down = true })
    shot(output, "standalone-" .. slug .. "-submenu")
    assert(dialog._assistant_submenu == menu and UIManager:getTopmostVisibleWidget() == menu
        and menu.movable.anchor() == first.dimen, "Standalone anchor did not follow its trigger")
    menus.close(dialog)
    assert(not dialog._assistant_submenu and UIManager:getTopmostVisibleWidget() == dialog,
        "Standalone submenu did not release its owner slot")
    local last = assert(dialog:getButtonById(tostring(#labels)))
    for _ = 1, #rows do
        if last.dimen.y >= viewport.y and last.dimen.y + last.dimen.h <= viewport.y + viewport.h then break end
        local before_y = paging:getScrolledOffset().y
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "swipe", direction = "north", distance = math.floor(viewport.h * 0.8), time = time.now(),
            pos = Geom:new{ x = viewport.x + math.floor(viewport.w / 2), y = viewport.y + math.floor(viewport.h * 0.9) },
        }))
        UIManager:forceRePaint()
        assert(paging:getScrolledOffset().y > before_y, "Cannot scroll to the last standalone command")
    end
    shot(output, "standalone-" .. slug .. "-last")
    assert(last.dimen.y >= viewport.y and last.dimen.y + last.dimen.h <= viewport.y + viewport.h,
        "The last standalone command is hidden")
    local right = math.min(last.dimen.x + last.dimen.w, viewport.x + viewport.w - paging:getScrollbarWidth())
    assert(right > last.dimen.x, "The last standalone command lost its hit area")
    gesture("tap", last.dimen, right - last.dimen.x - 1)
    assert(#calls == 2 and calls[1] == 1 and calls[2] == #labels,
        "Standalone panel edge taps went to the wrong commands: " .. table.concat(calls, ","))
    log:write(("%s\t%d\t%d\t%d\t%d\t%d\n"):format(panel, threshold, threshold - 1, #rows, calls[1], calls[2]))
    UIManager:close(dialog)
end

function Control.standalone(output, modules)
    assert(not package.loaded.kindle_action_layout and not package.loaded.kindle_dialog_ownership,
        "The standalone fixture loaded KindleHF shared modules")
    local grid = dofile(modules .. "/action_grid.lua")
    local menus = dofile(modules .. "/action_menu.lua")
    local log = assert(io.open(output .. "/standalone-assistant.tsv", "w"))
    log:write("panel\tpair-fits\twraps-at\trows\tfirst-tap\tlast-tap\n")
    checkAssistantPanel(output, grid, menus, "Quick Settings", 18, log)
    checkAssistantPanel(output, grid, menus, "Quick Actions", 16, log)
    log:close()
    assert(not package.loaded.kindle_action_layout and not package.loaded.kindle_dialog_ownership,
        "The standalone fixture loaded KindleHF shared modules while running")
end

return Control
