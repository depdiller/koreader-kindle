return function(_, T, Constants, showMessage)
    -- Privacy & Data submenu
    return {
        id = "privacy_data",
        type = "submenu",
        text = _("Privacy & Data"),
        emoji = "🔒",
        items = {
            -- Trusted Providers
            {
                id = "trusted_providers",
                type = "action",
                text_func = function(plugin)
                    local f = plugin.settings:readSetting("features") or {}
                    local trusted = f.trusted_providers or {}
                    if #trusted == 0 then
                        return _("Trusted Providers: None")
                    else
                        return T(_("Trusted Providers: %1"), table.concat(trusted, ", "))
                    end
                end,
                help_text = _("Providers you trust bypass all data sharing controls below AND text extraction. All data types (highlights, annotations, notebook, book text) are available without toggling individual settings. Use for local Ollama instances or providers you fully trust."),
                callback = "showTrustedProvidersDialog",
                separator = true,
            },
            -- Quick Presets
            {
                id = "privacy_preset_default",
                type = "action",
                text = _("Preset: Default"),
                help_text = _("Recommended balance. Share reading progress and chapter info for context-aware features. Personal content (highlights, annotations, notebook) stays private."),
                callback = "applyPrivacyPresetDefault",
                keep_menu_open = true,
            },
            {
                id = "privacy_preset_minimal",
                type = "action",
                text = _("Preset: Minimal"),
                help_text = _("Maximum privacy. Disable all extended data sharing including progress and chapter info. Only your question and book metadata are sent."),
                callback = "applyPrivacyPresetMinimal",
                keep_menu_open = true,
            },
            {
                id = "privacy_preset_full",
                type = "action",
                text = _("Preset: Full"),
                help_text = _("Enable all data sharing for full functionality. Does not enable text extraction (see Text Extraction submenu)."),
                callback = "applyPrivacyPresetFull",
                keep_menu_open = true,
                separator = true,
            },
            -- Individual toggles
            {
                id = "enable_annotations_sharing",
                type = "toggle",
                text = _("Allow Annotation Notes"),
                path = "features.enable_annotations_sharing",
                default = false,
                help_text = _("Share your personal notes attached to highlights with the AI. Automatically enables highlight sharing. Used by Analyze Notes, Connect with Notes, and actions with {annotations} placeholders."),
                on_change = function(new_value, plugin)
                    if new_value then
                        -- Auto-enable highlights (annotations implies highlights)
                        local f = plugin.settings:readSetting("features") or {}
                        f.enable_highlights_sharing = true
                        plugin.settings:saveSetting("features", f)
                        plugin.settings:flush()
                        plugin:updateConfigFromSettings()
                    end
                end,
                refresh_menu = true,
            },
            {
                id = "enable_highlights_sharing",
                type = "toggle",
                text = _("Allow Highlights"),
                path = "features.enable_highlights_sharing",
                default = false,
                help_text = _("Share your highlighted text passages with the AI. Used by X-Ray, Recap, and actions with {highlights} placeholders. Does not include personal notes."),
                enabled_func = function(plugin)
                    -- Grayed out when annotations is enabled (annotations implies highlights)
                    local f = plugin.settings:readSetting("features") or {}
                    return f.enable_annotations_sharing ~= true
                end,
            },
            {
                id = "enable_notebook_sharing",
                type = "toggle",
                text = _("Allow Notebook"),
                path = "features.enable_notebook_sharing",
                default = false,
                help_text = _("Send notebook entries to AI. Used by Connect with Notes and actions with {notebook} placeholder."),
            },
            {
                id = "enable_progress_sharing",
                type = "toggle",
                text = _("Allow Reading Progress"),
                path = "features.enable_progress_sharing",
                default = true,
                help_text = _("Send current reading position (percentage). Used by X-Ray, Recap."),
            },
            {
                id = "enable_stats_sharing",
                type = "toggle",
                text = _("Allow Chapter Info"),
                path = "features.enable_stats_sharing",
                default = true,
                help_text = _("Send current chapter title, chapters read count, and time since last opened. Used by Recap."),
                separator = true,
            },
            require("koassistant.catalog.settings.extraction")(_, Constants, showMessage),
        },
    }
end
