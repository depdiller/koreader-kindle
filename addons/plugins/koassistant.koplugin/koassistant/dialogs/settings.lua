return function(options, temp_config, history, plugin)
    options.settings_callback = function(path, value)
        -- Update plugin settings if plugin instance is available
        if plugin and plugin.settings then
            local parts = {}
            for part in path:gmatch("[^.]+") do
                table.insert(parts, part)
            end

            -- Navigate to the setting and update it
            local setting = plugin.settings
            for i = 1, #parts - 1 do
                setting = setting:readSetting(parts[i]) or {}
            end

            -- Update the final value
            if setting then
                local existing = plugin.settings:readSetting(parts[1]) or {}
                if #parts == 2 then
                    existing[parts[2]] = value
                end
                plugin.settings:saveSetting(parts[1], existing)
                plugin.settings:flush()

                -- Also update configuration object
                plugin:updateConfigFromSettings()

                -- Update temp_config if it exists
                if temp_config and temp_config.features and parts[1] == "features" and parts[2] == "show_debug_in_chat" then
                    temp_config.features.show_debug_in_chat = value
                end
            end
        end
    end
    options.update_debug_callback = function(enabled)
        -- Update debug display setting in history if available
        if history and history.show_debug_in_chat ~= nil then
            history.show_debug_in_chat = enabled
        end
    end
end
