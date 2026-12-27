return function(_, T, refreshDictionary, bypassLabel)
    -- Dictionary Settings
    return {
        id = "dictionary_settings",
        type = "submenu",
        text = _("AI lookup settings"),
        emoji = "📖",
        items = {
            {
                id = "enable_dictionary_hook",
                type = "toggle",
                text = _("AI Buttons in Dictionary Popup"),
                path = "features.enable_dictionary_hook",
                default = true,
                help_text = _("Show Dict AI and other configured actions in KOReader’s dictionary popup"),
            },
            {
                id = "dictionary_language",
                type = "submenu",
                text_func = function(plugin)
                    local f = plugin.settings:readSetting("features") or {}
                    local lang = f.dictionary_language
                    if lang == nil or lang == "" then
                        return _("Response Language: (Follow Input)")
                    elseif lang == "__FOLLOW_TRANSLATION__" then
                        return _("Response Language: (Follow Translation)")
                    elseif lang == "__FOLLOW_PRIMARY__" then
                        return _("Response Language: (Follow Primary)")
                    end
                    return T(_("Response Language: %1"), plugin:getLanguageDisplay(lang))
                end,
                callback = "buildDictionaryLanguageMenu",
            },
            {
                id = "dictionary_context_mode",
                type = "submenu",
                text_func = function(plugin)
                    local f = plugin.settings:readSetting("features") or {}
                    local mode = f.dictionary_context_mode or "none"
                    local labels = {
                        sentence = _("Sentence"),
                        paragraph = _("Paragraph"),
                        characters = _("Characters"),
                        none = _("None"),
                    }
                    return T(_("Context Mode: %1"), labels[mode] or mode)
                end,
                callback = "buildDictionaryContextModeMenu",
            },
            {
                id = "dictionary_context_chars",
                type = "spinner",
                text = _("Context Characters"),
                path = "features.dictionary_context_chars",
                default = 100,
                min = 20,
                max = 500,
                step = 10,
                help_text = _("Number of characters to include before/after the word when Context Mode is 'Characters'"),
                enabled_func = function(plugin)
                    local f = plugin.settings:readSetting("features") or {}
                    return f.dictionary_context_mode == "characters"
                end,
            },
            {
                id = "dictionary_disable_auto_save",
                type = "toggle",
                text = _("Disable Auto-save for AI lookups"),
                path = "features.dictionary_disable_auto_save",
                default = true,
                help_text = _("When enabled, dictionary lookups are not auto-saved. When disabled, dictionary chats follow your general chat saving settings. You can always save manually from an expanded view."),
            },
            {
                id = "dictionary_copy_content",
                type = "dropdown",
                text = _("Copy Content"),
                path = "features.dictionary_copy_content",
                default = "response",
                options = {
                    { value = "global", label = _("Follow global setting") },
                    { value = "ask", label = _("Ask every time") },
                    { value = "full", label = _("Full (metadata + chat)") },
                    { value = "qa", label = _("Question + Response") },
                    { value = "response", label = _("Definition only (Recommended)") },
                    { value = "everything", label = _("Everything (debug)") },
                },
                help_text = _("What to include when copying in dictionary view."),
            },
            {
                id = "dictionary_note_content",
                type = "dropdown",
                text = _("Note Content"),
                path = "features.dictionary_note_content",
                default = "response",
                options = {
                    { value = "global", label = _("Follow global setting") },
                    { value = "ask", label = _("Ask every time") },
                    { value = "full", label = _("Full (metadata + chat)") },
                    { value = "qa", label = _("Question + Response") },
                    { value = "response", label = _("Definition only (Recommended)") },
                    { value = "everything", label = _("Everything (debug)") },
                },
                help_text = _("What to include when saving dictionary results to a note."),
            },
            {
                id = "dictionary_enable_streaming",
                type = "toggle",
                text = _("Enable Streaming"),
                path = "features.dictionary_enable_streaming",
                default = true,
                help_text = _("Stream dictionary responses in real-time. Disable to wait for complete response."),
            },
            {
                id = "dictionary_popup_actions",
                type = "action",
                text = _("Dictionary Popup Actions"),
                callback = "showDictionaryPopupManager",
                help_text = _("Configure which actions appear in the dictionary popup"),
            },
            {
                id = "dictionary_bypass_enabled",
                type = "toggle",
                text = _("Use AI for word lookups"),
                path = "features.dictionary_bypass_enabled",
                default = false,
                help_text = _("Run the configured AI action for a word gesture in a book. Explicit Dictionary commands still open KOReader’s dictionary."),
                on_change = function(new_value, plugin)
                    refreshDictionary(plugin)
                end,
            },
            {
                id = "dictionary_bypass_action",
                type = "submenu",
                text_func = function(plugin)
                    local f = plugin.settings:readSetting("features") or {}
                    local action_id = f.dictionary_bypass_action or "dictionary"
                    return bypassLabel(action_id)
                end,
                callback = "buildDictionaryBypassActionMenu",
                help_text = _("Action to trigger when dictionary bypass is enabled"),
            },
        },
    }
end
