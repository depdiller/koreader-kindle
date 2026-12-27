local _ = require("koassistant_gettext")
local T = require("ffi/util").template

local Inputs = {}

function Inputs.field(self, plugin, item, menu_item, schema)
    local numeric = item.type == "number"
    menu_item.callback = function()
        local InputDialog = require("ui/widget/inputdialog")
        local UIManager = require("ui/uimanager")
        local value = self:getSettingValue(plugin, item.path or item.id)
        local options = { title = item.text }
        if numeric then
            options.input = tostring(value or item.default)
            options.input_type = "number"
            options.description = item.description
        else
            if value == nil or value == "" then value = item.default or "" end
            options.input = value
            options.input_hint = item.description
        end

        local dialog
        local function save()
            local input = dialog:getInputText()
            if numeric then
                input = tonumber(input)
                local valid, err = schema:validateSetting(item.id, input)
                if not valid then
                    local InfoMessage = require("ui/widget/infomessage")
                    UIManager:show(InfoMessage:new{ text = err or _("Invalid value") })
                    return
                end
            end
            self:setSettingValue(plugin, item.path or item.id, input)
            plugin:updateConfigFromSettings()
            UIManager:close(dialog)
        end
        options.buttons = {{
            {
                text = _("Close"),
                id = "close",
                callback = function()
                    UIManager:close(dialog)
                end,
            },
            {
                text = _("OK"),
                is_enter_default = not numeric or nil,
                callback = save,
            },
        }}
        dialog = InputDialog:new(options)
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end
end

function Inputs.spinner(self, plugin, item, menu_item)
    -- Spinner widget for numbers (like Temperature, Thinking Budget)
    menu_item.text_func = function()
        local value = self:getSettingValue(plugin, item.path or item.id) or item.default
        local formatted
        if item.precision then
            formatted = string.format(item.precision, value)
        else
            formatted = tostring(value)
        end
        return T(item.text .. ": %1", formatted)
    end
    menu_item.callback = function(touchmenu_instance)
        local SpinWidget = require("ui/widget/spinwidget")
        local UIManager = require("ui/uimanager")
        local current = self:getSettingValue(plugin, item.path or item.id) or item.default
        local spin = SpinWidget:new{
            value = current,
            value_min = item.min or 0,
            value_max = item.max or 100,
            value_step = item.step or 1,
            precision = item.precision,
            ok_text = _("Set"),
            title_text = item.title or item.text,
            info_text = item.info_text or item.description,
            default_value = item.default,  -- Enables "Use default" button
            callback = function(spin)
                self:setSettingValue(plugin, item.path or item.id, spin.value)
                plugin:updateConfigFromSettings()
                if touchmenu_instance then
                    touchmenu_instance:updateItems()
                end
            end,
        }
        UIManager:show(spin)
    end
    menu_item.keep_menu_open = true
end

return Inputs
