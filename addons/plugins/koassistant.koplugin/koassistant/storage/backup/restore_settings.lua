local LuaSettings = require("luasettings")
local lfs = require("libs/libkoreader-lfs")
local FileStorage = require("koassistant_file_storage")

local function mergeFeatures(current, backup, restore_api_keys)
    if restore_api_keys and backup.api_keys then
        current.api_keys = current.api_keys or {}
        for provider, key in pairs(backup.api_keys) do
            current.api_keys[provider] = key
        end
    end
    for key, value in pairs(backup) do
        if key ~= "api_keys" then current[key] = value end
    end
    return current
end

local function validateFeatures(manager, features, warnings)
    if not features.custom_actions then return end
    local actions, issues = manager:_validateCustomActions(features.custom_actions)
    features.custom_actions = actions
    for _, warning in ipairs(issues) do table.insert(warnings, warning) end
end

local function restoreFields(manager, current, data, warnings)
    for key, value in pairs(data) do
        if key ~= "features" then
            local issues
            if key == "builtin_action_overrides" then
                value, issues = manager:_validateActionOverrides(value)
            elseif key == "custom_actions" then
                value, issues = manager:_validateCustomActions(value)
            end
            current:saveSetting(key, value)
            if issues then
                for _, warning in ipairs(issues) do table.insert(warnings, warning) end
            end
        end
    end
end

local function import(manager, path, source, merge, restore_api_keys, warnings)
    local current, backup, features
    if merge then
        current = LuaSettings:open(path)
        backup = LuaSettings:open(source)
        local before = current:readSetting("features") or {}
        features = mergeFeatures(before, backup:readSetting("features") or {}, restore_api_keys)
        validateFeatures(manager, features, warnings)
    else
        backup = LuaSettings:open(source)
        features = backup:readSetting("features") or {}
        validateFeatures(manager, features, warnings)
        current = LuaSettings:open(path)
        if not restore_api_keys then
            local before = current:readSetting("features") or {}
            features.api_keys = before.api_keys
        end
    end
    current:saveSetting("features", features)
    restoreFields(manager, current, backup.data, warnings)
    assert(FileStorage.writeTable(path, current.data))
end

return function(self, temp_dir, merge, restore_api_keys, warnings)
    local source = temp_dir .. "/settings/koassistant_settings.lua"
    if lfs.attributes(source, "mode") == "file" then
        import(self, self.SETTINGS_DIR .. "/koassistant_settings.lua", source, merge, restore_api_keys, warnings)
    end

    -- Restore pinned artifact files (general + multi-book)
    local backup_pinned_general = temp_dir .. "/settings/koassistant_pinned_general.lua"
    if lfs.attributes(backup_pinned_general, "mode") == "file" then
        assert(self:_copyFile(backup_pinned_general, self.SETTINGS_DIR .. "/koassistant_pinned_general.lua"))
    end
    local backup_pinned_multi = temp_dir .. "/settings/koassistant_pinned_multi_book.lua"
    if lfs.attributes(backup_pinned_multi, "mode") == "file" then
        assert(self:_copyFile(backup_pinned_multi, self.SETTINGS_DIR .. "/koassistant_pinned_multi_book.lua"))
    end
end
