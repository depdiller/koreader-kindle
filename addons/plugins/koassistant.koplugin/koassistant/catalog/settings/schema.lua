-- Lookups, validation and reset semantics are independent of the menu builders.
return function(items)
    local SettingsSchema = {
        items = items,

        -- Helper functions for schema usage
        getItemById = function(self, item_id, items_list)
            items_list = items_list or self.items
            for _idx, item in ipairs(items_list) do
                if item.id == item_id then
                    return item
                end
                -- Check submenu items
                if item.type == "submenu" and item.items then
                    local found = self:getItemById(item_id, item.items)
                    if found then
                        return found
                    end
                end
            end
            return nil
        end,

        -- Get the path for dependency resolution
        getItemPath = function(self, item_id, items_list)
            local item = self:getItemById(item_id, items_list)
            if item then
                return item.path or item.id
            end
            return item_id
        end,

        -- Validate a settings value against its schema
        validateSetting = function(self, item_id, value)
            local item = self:getItemById(item_id)
            if not item then
                return false, "Unknown setting: " .. item_id
            end

            if item.type == "toggle" then
                return type(value) == "boolean", "Value must be true or false"
            elseif item.type == "number" or item.type == "spinner" then
                if type(value) ~= "number" then
                    return false, "Value must be a number"
                end
                if item.min and value < item.min then
                    return false, string.format("Value must be at least %d", item.min)
                end
                if item.max and value > item.max then
                    return false, string.format("Value must be at most %d", item.max)
                end
                return true
            elseif item.type == "text" then
                return type(value) == "string", "Value must be text"
            elseif item.type == "radio" then
                for _idx, option in ipairs(item.options) do
                    if option.value == value then
                        return true
                    end
                end
                return false, "Invalid option selected"
            end

            return true -- No validation for other types
        end,
    }

    -- Extract all defaults from schema into a flat table
    -- Returns: { ["features.render_markdown"] = true, ["features.default_temperature"] = 0.7, ... }
    function SettingsSchema.getDefaults()
        local defaults = {}

        local function extractFromItems(items)
            for _idx, item in ipairs(items) do
                -- Extract default from item if it has path and default
                if item.path and item.default ~= nil then
                    defaults[item.path] = item.default
                end
                -- Recurse into submenus
                if item.items then
                    extractFromItems(item.items)
                end
            end
        end

        extractFromItems(SettingsSchema.items)
        return defaults
    end

    -- Apply defaults to features table (used by reset functions)
    -- @param features: current features table
    -- @param preserve: table of paths to preserve (e.g., {"features.api_keys", "features.custom_behaviors"})
    -- @return: new features table with defaults applied
    function SettingsSchema.applyDefaults(features, preserve)
        local defaults = SettingsSchema.getDefaults()
        local preserved_values = {}

        -- Save preserved values
        for _idx, path in ipairs(preserve or {}) do
            local key = path:match("^features%.(.+)$")
            if key and features[key] ~= nil then
                preserved_values[key] = features[key]
            end
        end

        -- Build new features with defaults
        local new_features = {}
        for path, default in pairs(defaults) do
            local key = path:match("^features%.(.+)$")
            if key then
                new_features[key] = default
            end
        end

        -- Restore preserved values
        for key, value in pairs(preserved_values) do
            new_features[key] = value
        end

        -- Keep migration flags
        new_features.behavior_migrated = true
        new_features.prompts_migrated_v2 = true

        return new_features
    end

    return SettingsSchema
end
