local _ = require("koassistant_gettext")
local logger = require("logger")
local T = require("ffi/util").template

local Controls = {}

function Controls.toggle(self, plugin, item, menu_item)
    menu_item.checked_func = function()
        local value = self:getSettingValue(plugin, item.path or item.id)
        -- If value is nil, use the default from the schema
        if value == nil then
            return item.default == true
        end
        return value == true
    end
    menu_item.callback = function(touchmenu_instance)
        local current = self:getSettingValue(plugin, item.path or item.id)
        -- If value is nil, use the default from the schema
        if current == nil then
            current = item.default == true
        end
        self:setSettingValue(plugin, item.path or item.id, not current)
        plugin:updateConfigFromSettings()

        -- Call on_change callback if provided
        if item.on_change then
            item.on_change(not current, plugin)
        end

        -- If this toggle affects dependencies, refresh the menu
        if item.refresh_menu or item.id == "auto_save_all_chats" then
            if touchmenu_instance then
                touchmenu_instance:updateItems()
            end
        end
    end
    menu_item.keep_menu_open = true
end

function Controls.choices(self, plugin, item, menu_item)
    local dropdown = item.type == "dropdown"
    local function read()
        local value = self:getSettingValue(plugin, item.path or item.id)
        if value == nil then return item.default end
        return value
    end
    if dropdown then
        menu_item.text_func = function()
            local value = read()
            -- Find the label for current value
            local current_label = value
            for _idx, option in ipairs(item.options) do
                if option.value == value then
                    current_label = option.label
                    break
                end
            end
            return T(item.text .. ": %1", current_label)
        end
    end

    local label = dropdown and "label" or "text"
    menu_item.sub_item_table = {}
    for _, option in ipairs(item.options) do
        table.insert(menu_item.sub_item_table, {
            text = option[label],
            radio = true,
            checked_func = function()
                return read() == option.value
            end,
            callback = function()
                local old_value
                if dropdown then old_value = read() end
                self:setSettingValue(plugin, item.path or item.id, option.value)
                plugin:updateConfigFromSettings()
                if dropdown and item.on_change then
                    item.on_change(option.value, plugin, old_value)
                end
            end,
            keep_menu_open = true,
        })
    end
end

function Controls.action(self, plugin, item, menu_item)
    local function invoke(touchmenu_instance)
        if plugin[item.callback] then
            plugin[item.callback](plugin, touchmenu_instance)
        else
            logger.warn("Settings action callback not found:", item.callback)
        end
    end
    if item.confirm then
        menu_item.callback = function(touchmenu_instance)
            local ConfirmBox = require("ui/widget/confirmbox")
            local UIManager = require("ui/uimanager")
            UIManager:show(ConfirmBox:new{
                text = item.confirm_text or _("Are you sure?"),
                ok_callback = function()
                    invoke(touchmenu_instance)
                end,
            })
        end
    else
        menu_item.callback = invoke
    end
    -- Support keep_menu_open for action items
    if item.keep_menu_open then
        menu_item.keep_menu_open = true
    end
end

function Controls.submenu(self, plugin, item, menu_item, schema)
    if item.callback then
        -- Callback-based submenu
        menu_item.sub_item_table_func = function()
            if plugin[item.callback] then
                return plugin[item.callback](plugin)
            else
                logger.warn("Submenu callback not found:", item.callback)
                return {}
            end
        end
    elseif item.dynamic then
        -- Dynamic submenu (like provider config)
        menu_item.sub_item_table_func = function()
            return plugin:getProviderConfigMenuItems()
        end
    elseif item.items then
        -- Static submenu with predefined items
        menu_item.sub_item_table = {}
        for _idx, subitem in ipairs(item.items) do
            local submenu_item = self:createMenuItem(plugin, subitem, schema)
            if submenu_item then
                table.insert(menu_item.sub_item_table, submenu_item)
            end
        end
    end
end

return Controls
