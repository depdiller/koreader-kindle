local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")

-- Runs before reader.lua opens the profile and selects the gettext locale.
local root = DataStorage:getDataDir()
local settings = LuaSettings:open(root .. "/settings.reader.lua")
local migrate = dofile(root .. "/patches/kindlehf/platform/locale.lua")
local changes = migrate{
    migrated = settings:isTrue("kindle_english_ui_migrated"),
    language = settings:readSetting("language"),
    has_keyboard = settings:has("keyboard_layout"),
    layouts = settings:readSetting("keyboard_layouts"),
    migration_date = settings:readSetting("last_migration_date"),
}
if not changes then return end
for _, change in ipairs(changes) do
    settings:saveSetting(change[1], change[2])
end
settings:flush()
