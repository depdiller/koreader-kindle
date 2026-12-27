return function(_, T, getLanguages)
    -- AI Language Settings submenu
    return {
        id = "ai_language_settings",
        type = "submenu",
        text = _("AI Language Settings"),
        emoji = "🌐",
        items = {
            {
                id = "interaction_languages",
                type = "submenu",
                text_func = function(plugin)
                    local f = plugin.settings:readSetting("features") or {}
                    local langs = f.interaction_languages or {}
                    if #langs == 0 then
                        -- Fall back to old format for display
                        local old = f.user_languages or ""
                        if old == "" then
                            -- Show auto-detected language if available
                            local Languages = getLanguages()
                            local detected = Languages.detectFromKOReader()
                            if detected then
                                return T(_("Your Languages: %1 (auto)"), Languages.getDisplay(detected))
                            end
                            return _("Your Languages: (not set)")
                        end
                        return T(_("Your Languages: %1"), old)
                    end
                    -- Convert to native script display
                    local display_langs = {}
                    for _i, lang in ipairs(langs) do
                        table.insert(display_langs, plugin:getLanguageDisplay(lang))
                    end
                    return T(_("Your Languages: %1"), table.concat(display_langs, ", "))
                end,
                callback = "buildInteractionLanguagesSubmenu",
            },
            {
                id = "primary_language",
                type = "submenu",
                text_func = function(plugin)
                    local primary = plugin:getEffectivePrimaryLanguage()
                    if not primary or primary == "" then
                        return _("Primary Language: (not set)")
                    end
                    return T(_("Primary Language: %1"), plugin:getLanguageDisplay(primary))
                end,
                callback = "buildPrimaryLanguageMenu",
            },
            {
                id = "additional_languages",
                type = "submenu",
                text_func = function(plugin)
                    local f = plugin.settings:readSetting("features") or {}
                    local langs = f.additional_languages or {}
                    if #langs == 0 then
                        return _("Additional Languages: (none)")
                    end
                    -- Convert to native script display
                    local display_langs = {}
                    for _i, lang in ipairs(langs) do
                        table.insert(display_langs, plugin:getLanguageDisplay(lang))
                    end
                    return T(_("Additional Languages: %1"), table.concat(display_langs, ", "))
                end,
                callback = "buildAdditionalLanguagesSubmenu",
            },
        },
    }
end
