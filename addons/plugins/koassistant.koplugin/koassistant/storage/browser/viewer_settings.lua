local UIManager = require("ui/uimanager")

return function(ui, config, path, value)
    local plugin = ui and ui.koassistant
    if not plugin then
        local top_widget = UIManager:getTopmostVisibleWidget()
        if top_widget and top_widget.ui and top_widget.ui.koassistant then
            plugin = top_widget.ui.koassistant
        end
    end

    if plugin and plugin.settings then
        local parts = {}
        for part in path:gmatch("[^.]+") do
            table.insert(parts, part)
        end

        if #parts == 1 then
            plugin.settings:saveSetting(parts[1], value)
        elseif #parts == 2 then
            local group = plugin.settings:readSetting(parts[1]) or {}
            group[parts[2]] = value
            plugin.settings:saveSetting(parts[1], group)
        end
        plugin.settings:flush()

        if config and config.features and parts[1] == "features" and parts[2] == "show_debug_in_chat" then
            config.features.show_debug_in_chat = value
        end
    end
end
