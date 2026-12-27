local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")

local CustomTemperature = {}

-- Temperature selector for custom quick settings
function CustomTemperature:showCustomTemperatureSelector(state)
    local buttons = {}

    -- Global option
    table.insert(buttons, {
        {
            text = (state.temperature == nil and "● " or "○ ") .. _("Global (use setting)"),
            callback = function()
                state.temperature = nil
                UIManager:close(self.custom_temp_dialog)
                UIManager:close(self.custom_quick_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        },
    })

    -- Temperature presets
    local temps = { 0.0, 0.3, 0.5, 0.7, 1.0 }
    for _idx, temp in ipairs(temps) do
        local is_selected = state.temperature == temp
        table.insert(buttons, {
            {
                text = (is_selected and "● " or "○ ") .. string.format("%.1f", temp),
                callback = function()
                    state.temperature = temp
                    UIManager:close(self.custom_temp_dialog)
                    UIManager:close(self.custom_quick_dialog)
                    self:showCustomQuickSettingsDialog(state)
                end,
            },
        })
    end

    -- Cancel
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.custom_temp_dialog)
            end,
        },
    })

    self.custom_temp_dialog = ButtonDialog:new{
        title = _("Select Temperature"),
        buttons = buttons,
    }
    UIManager:show(self.custom_temp_dialog)
end

return CustomTemperature
