local controls = ...
local Event = controls.Event
local Geom = controls.Geom
local Size = controls.Size
local UIManager = controls.UIManager
local time = controls.time
local tapButton = controls.tapButton
local screen = controls.screen
local top = controls.top
local bounds = controls.bounds
local layout = controls.layout
local closeTo = controls.closeTo

local function reveal(dialog, button)
    local crop = dialog.cropping_widget
    local viewport = crop and crop.dimen or dialog.movable.dimen
    for _ = 1, #dialog.buttontable.buttons_layout do
        local box = button.dimen
        if box.y >= viewport.y and box.y + box.h <= viewport.y + viewport.h then
            return crop and crop:getScrolledOffset().y or 0
        end
        assert(crop, "Offscreen action without a scrolling viewport")
        local previous = crop:getScrolledOffset().y
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "swipe", direction = "north", distance = math.floor(viewport.h * 0.8), time = time.now(),
            pos = Geom:new{ x = viewport.x + math.floor(viewport.w / 2), y = viewport.y + math.floor(viewport.h * 0.9) },
        }))
        UIManager:forceRePaint()
        assert(crop:getScrolledOffset().y > previous, "Cannot reach " .. button.text)
    end
    error("Action did not scroll into view: " .. button.text)
end

return function(reader, probe)
    local plugin = reader.koassistant
    plugin:onKOAssistantAISettings()
    local settings = top()
    assert(settings.title == "Quick Settings")
    probe("assistant.quick-panels/integrated-quick-settings-and-actions", "quick-settings", layout(settings))
    tapButton(settings.buttontable:getButtonById("provider"))
    probe("assistant.quick-panels/integrated-quick-settings-and-actions", "quick-provider", layout(settings._assistant_submenu))
    closeTo(reader)
    plugin:onKOAssistantQuickActions()
    local actions = top()
    assert(actions.title == "Quick Actions")
    probe("assistant.quick-panels/integrated-quick-settings-and-actions", "quick-actions", layout(actions))
    local rows = actions.buttontable.buttons_layout
    local offset = reveal(actions, rows[#rows][1])
    probe("assistant.quick-panels/integrated-quick-settings-and-actions", "quick-actions-last", tostring(offset))
    closeTo(reader)

    local grid = require("koassistant_ui.action_grid")
    local menu = require("koassistant_ui.action_menu")
    local ButtonDialog = require("ui/widget/buttondialog")
    local layoutModule, ownership = package.loaded.kindle_action_layout, package.loaded.kindle_dialog_ownership
    local ok, err = xpcall(function()
        package.loaded.kindle_action_layout, package.loaded.kindle_dialog_ownership = nil, nil
        local function minimum(text)
            return math.max(screen:scaleBySize(112), grid.labelWidth(text, false) + 2 * Size.margin.default)
        end
        local threshold = minimum("Short") + minimum("Detailed model name")
            + Size.line.medium + 2 * (Size.border.window + Size.padding.button)
        local owner = {}
        local function panel(width, columns, label)
            local specs, selected = {}, 0
            for i = 1, 32 do
                specs[i] = { text = i % 2 == 1 and "Short" or "Detailed model name",
                    id = tostring(i), callback = function() selected = i end }
            end
            local buttons, actual = grid.layout(specs, width, 8.5)
            assert(#buttons[1] == columns and #buttons == 32 / columns)
            local dialog = ButtonDialog:new{ buttons = buttons, width = actual }
            menu.show(owner, dialog)
            assert(top() == dialog and owner._assistant_submenu == dialog)
            local first = dialog.buttontable:getButtonById("1")
            tapButton(first)
            assert(selected == 1)
            probe("assistant.quick-panels/standalone-grid-and-menu-stub", label .. "-first", layout(dialog))
            local last = dialog.buttontable:getButtonById("32")
            reveal(dialog, last)
            tapButton(last)
            assert(selected == 32)
            probe("assistant.quick-panels/standalone-grid-and-menu-stub", label .. "-last", bounds(last.dimen))
            menu.close(owner)
            assert(not owner._assistant_submenu)
        end
        panel(threshold, 2, "paired")
        panel(threshold - 1, 1, "wrapped")
    end, debug.traceback)
    package.loaded.kindle_action_layout, package.loaded.kindle_dialog_ownership = layoutModule, ownership
    assert(ok, err)
end
