local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")

-- Runs before reader.lua opens the profile and selects the gettext locale.
local settings = LuaSettings:open(DataStorage:getDataDir() .. "/settings.reader.lua")
if not settings:isTrue("kindle_english_ui_migrated") then
    local previous_language = settings:readSetting("language")
    -- KOReader uses the old interface locale as the implicit keyboard layout.
    if previous_language and not settings:has("keyboard_layout") then
        settings:saveSetting("keyboard_layout", previous_language == "C" and "en" or previous_language)
    end
    local layouts = settings:readSetting("keyboard_layouts", {})
    if previous_language == "ru" and type(layouts) == "table" and next(layouts) == nil then
        local migration = settings:readSetting("last_migration_date", 0)
        -- KOReader upgrades the pre-20210831 map later in startup.
        local enabled_layouts = migration < 20210831 and { en = true, ru = true } or { "en", "ru" }
        settings:saveSetting("keyboard_layouts", enabled_layouts)
    end
    if previous_language and previous_language ~= "C" and previous_language ~= "en" then
        settings:saveSetting("kindle_content_locale", previous_language)
    end
    settings:saveSetting("language", "C")
    settings:saveSetting("kindle_english_ui_migrated", true)
    settings:flush()
end
