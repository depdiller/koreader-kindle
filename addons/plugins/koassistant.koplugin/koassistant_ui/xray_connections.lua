local ActionGrid = require("koassistant_ui.action_grid")
local ActionMenu = require("koassistant_ui.action_menu")
local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local Screen = Device.screen
local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
local Size = require("ui/size")
local TextViewer = require("ui/widget/textviewer")
local _ = require("koassistant_gettext")

local function showList(label, connection_buttons, viewer)
    -- Keep a full touch target outside each side even when the list scrolls.
    local width = math.min(math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9),
        Screen:getWidth() - 2 * ActionGrid.target() - ScrollableContainer:getScrollbarWidth())
    local inner_width = width - 2 * (Size.border.window + Size.padding.button)
    local layout = package.loaded.kindle_action_layout
    local rows = {}
    for i, button in ipairs(connection_buttons) do
        if layout and ActionGrid.labelWidth(button.text, false) > inner_width then
            button.width = inner_width
            layout.wrapLabel(button, 3)
        end
        rows[i] = { button }
    end
    local dialog = ButtonDialog:new{
        title = label,
        buttons = rows,
        width = width,
    }
    if layout then
        layout.installWrappedLabels(dialog)
        layout.dismissOnViewportChange(dialog)
    end
    ActionMenu.show(viewer, dialog)
end

return function(buttons_rows, connection_buttons, has_connections, viewer)
    local count = #connection_buttons
    local needs_list = count > 3
    if count > 0 and not needs_list then
        local dock_width = Screen:getWidth() - 2 * TextViewer.button_padding
        local cell_width = math.floor((dock_width - (count - 1) * Size.line.medium) / count)
        for _, button in ipairs(connection_buttons) do
            if ActionGrid.labelWidth(button.text, false) > cell_width then
                needs_list = true
                break
            end
        end
    end
    if needs_list then
        local label = has_connections and _("Connections") or _("References")
        table.insert(buttons_rows, {{
            id = "connections", text = label,
            callback = function() showList(label, connection_buttons, viewer()) end,
        }})
    elseif count > 0 then
        table.insert(buttons_rows, connection_buttons)
    end
end
