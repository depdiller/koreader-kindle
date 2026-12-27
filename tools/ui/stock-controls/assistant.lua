local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local time = require("ui/time")
local UIManager = require("ui/uimanager")

local fixture = ...
local gesture = fixture.gesture
local screen = fixture.screen
local shot = fixture.shot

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

local function standalone(output, modules)
    assert(not package.loaded.kindle_action_layout and not package.loaded.kindle_dialog_ownership,
        "The standalone fixture loaded KindleHF shared modules")
    -- Use the same module names as the plugin, including nested UI dependencies.
    local path = package.path
    package.path = modules .. "/?.lua;" .. path
    local ok, grid, menus = xpcall(function()
        assert(not package.loaded["koassistant_ui.action_grid"] and not package.loaded["koassistant_ui.action_menu"])
        return require("koassistant_ui.action_grid"), require("koassistant_ui.action_menu")
    end, debug.traceback)
    package.path = path
    if not ok then error(grid) end
    local log = assert(io.open(output .. "/standalone-assistant.tsv", "w"))
    log:write("panel\tpair-fits\twraps-at\trows\tfirst-tap\tlast-tap\n")
    checkAssistantPanel(output, grid, menus, "Quick Settings", 18, log)
    checkAssistantPanel(output, grid, menus, "Quick Actions", 16, log)
    log:close()
    assert(not package.loaded.kindle_action_layout and not package.loaded.kindle_dialog_ownership,
        "The standalone fixture loaded KindleHF shared modules while running")
end

return standalone
