-- Ordered changes to the old profile, before KOReader's own migrations run.
return function(profile)
    if profile.migrated then return end
    local changes = {}
    local function save(key, value)
        changes[#changes + 1] = { key, value }
    end

    local language = profile.language
    if language and not profile.has_keyboard then
        save("keyboard_layout", language == "C" and "en" or language)
    end
    -- LuaSettings:readSetting(key, default) used to persist these defaults.
    local layouts = profile.layouts
    if language == "ru" and (layouts == nil or type(layouts) == "table" and next(layouts) == nil) then
        local date = profile.migration_date
        if date == nil then
            date = 0
            save("last_migration_date", date)
        end
        -- KOReader upgrades the pre-20210831 map later in startup.
        save("keyboard_layouts", date < 20210831 and { en = true, ru = true } or { "en", "ru" })
    elseif layouts == nil then
        save("keyboard_layouts", {})
    end
    if language and language ~= "C" and language ~= "en" then
        save("kindle_content_locale", language)
    end
    save("language", "C")
    save("kindle_english_ui_migrated", true)
    return changes
end
