return function(_, T)
    -- Translate Settings
    return {
        id = "translate_settings",
        type = "submenu",
        text = _("Translate Settings"),
        emoji = "🌍",
        items = {
            -- Translation target (moved from Language Settings)
            {
                id = "translation_use_primary",
                type = "toggle",
                text = _("Translate to Primary Language"),
                path = "features.translation_use_primary",
                default = true,
                help_text = _("Use your primary language as the translation target. Disable to choose a different target."),
                on_change = function(new_value, plugin)
                    local f = plugin.settings:readSetting("features") or {}
                    if new_value then
                        f.translation_language = "__PRIMARY__"
                        plugin.settings:saveSetting("features", f)
                        plugin.settings:flush()
                    end
                end,
            },
            {
                id = "translation_language",
                type = "submenu",
                text_func = function(plugin)
                    local f = plugin.settings:readSetting("features") or {}
                    local target = f.translation_language
                    if target == "__PRIMARY__" or target == nil or target == "" then
                        local primary = plugin:getEffectivePrimaryLanguage() or "English"
                        target = primary
                    end
                    return T(_("Translation Target: %1"), plugin:getLanguageDisplay(target))
                end,
                callback = "buildTranslationLanguageMenu",
                depends_on = { id = "translation_use_primary", value = false },
                separator = true,
            },
            -- Translate view settings
            {
                id = "translate_disable_auto_save",
                type = "toggle",
                text = _("Disable Auto-Save for Translate"),
                path = "features.translate_disable_auto_save",
                default = true,
                help_text = _("Translations are not auto-saved. Save manually via → Chat button."),
            },
            {
                id = "translate_enable_streaming",
                type = "toggle",
                text = _("Enable Streaming"),
                path = "features.translate_enable_streaming",
                default = true,
                help_text = _("Stream translation responses in real-time."),
            },
            {
                id = "translate_copy_content",
                type = "dropdown",
                text = _("Copy Content"),
                path = "features.translate_copy_content",
                default = "response",
                options = {
                    { value = "global", label = _("Follow global setting") },
                    { value = "ask", label = _("Ask every time") },
                    { value = "full", label = _("Full (metadata + chat)") },
                    { value = "qa", label = _("Question + Response") },
                    { value = "response", label = _("Translation only") },
                    { value = "everything", label = _("Everything (debug)") },
                },
                help_text = _("What to include when copying in translate view."),
            },
            {
                id = "translate_note_content",
                type = "dropdown",
                text = _("Note Content"),
                path = "features.translate_note_content",
                default = "response",
                options = {
                    { value = "global", label = _("Follow global setting") },
                    { value = "ask", label = _("Ask every time") },
                    { value = "full", label = _("Full (metadata + chat)") },
                    { value = "qa", label = _("Question + Response") },
                    { value = "response", label = _("Translation only") },
                    { value = "everything", label = _("Everything (debug)") },
                },
                help_text = _("What to include when saving to note in translate view."),
                separator = true,
            },
            -- Original text visibility
            {
                id = "translate_hide_highlight_mode",
                type = "radio",
                text_func = function(plugin)
                    local f = plugin.settings:readSetting("features") or {}
                    -- Default matches schema default (hide_long)
                    local mode = f.translate_hide_highlight_mode or "hide_long"
                    local labels = {
                        follow_global = _("Follow Global"),
                        always_hide = _("Always Hide"),
                        hide_long = _("Hide Long"),
                        never_hide = _("Never Hide"),
                    }
                    return T(_("Original Text: %1"), labels[mode] or mode)
                end,
                path = "features.translate_hide_highlight_mode",
                default = "hide_long",
                options = {
                    { value = "follow_global", text = _("Follow Global (Display Settings)") },
                    { value = "always_hide", text = _("Always Hide") },
                    { value = "hide_long", text = _("Hide Long (by character count)") },
                    { value = "never_hide", text = _("Never Hide") },
                },
            },
            {
                id = "translate_long_highlight_threshold",
                type = "spinner",
                text = _("Long Text Threshold"),
                path = "features.translate_long_highlight_threshold",
                default = 280,
                min = 50,
                max = 1000,
                step = 10,
                help_text = _("Character count above which text is considered 'long'. Used when Original Text is set to 'Hide Long'."),
                enabled_func = function(plugin)
                    local f = plugin.settings:readSetting("features") or {}
                    return f.translate_hide_highlight_mode == "hide_long"
                end,
            },
            {
                id = "translate_hide_full_page",
                type = "toggle",
                text = _("Hide for Full Page Translate"),
                path = "features.translate_hide_full_page",
                default = true,
                help_text = _("Always hide original text for full page translations. Overrides all other visibility settings when enabled. Disable to use your normal Original Text setting above."),
            },
        },
    }
end
