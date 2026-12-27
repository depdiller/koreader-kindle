return function(_)
    return {
        id = "rendering_settings",
        type = "submenu",
        text = _("Rendering"),
        items = {
            {
                id = "render_markdown",
                type = "dropdown",
                text = _("View Mode"),
                path = "features.render_markdown",
                default = true,
                options = {
                    { value = true, label = _("Markdown") },
                    { value = false, label = _("Plain Text") },
                },
                help_text = _("Markdown renders formatting. Plain Text has better font support for Arabic/CJK."),
            },
            {
                id = "plain_text_options",
                type = "submenu",
                text = _("Plain Text Options"),
                separator = true,
                items = {
                    {
                        id = "strip_markdown_in_text_mode",
                        type = "toggle",
                        text = _("Apply Markdown Stripping"),
                        path = "features.strip_markdown_in_text_mode",
                        default = true,
                        help_text = _("Convert markdown syntax to readable plain text (headers, lists, etc). Disable to show raw markdown."),
                    },
                },
            },
            {
                id = "dictionary_text_mode",
                type = "toggle",
                text = _("Text Mode for Dictionary"),
                path = "features.dictionary_text_mode",
                default = false,
                help_text = _("Use Plain Text mode for dictionary popup. Better font support for non-Latin scripts."),
            },
            {
                id = "rtl_dictionary_text_mode",
                type = "toggle",
                text = _("Text Mode for RTL Dictionary"),
                path = "features.rtl_dictionary_text_mode",
                default = true,
                enabled_func = function(plugin)
                    local f = plugin.settings:readSetting("features") or {}
                    return not f.dictionary_text_mode
                end,
                help_text = _("Use Plain Text mode for dictionary popup when dictionary language is Arabic, Persian, or Urdu. Grayed out when Text Mode for Dictionary is enabled."),
            },
            {
                id = "rtl_translate_text_mode",
                type = "toggle",
                text = _("Text Mode for RTL Translate"),
                path = "features.rtl_translate_text_mode",
                default = true,
                help_text = _("Use Plain Text mode for translate popup when translation language is Arabic, Persian, or Urdu."),
            },
            {
                id = "rtl_chat_text_mode",
                type = "toggle",
                text = _("Auto RTL mode for Chat"),
                path = "features.rtl_chat_text_mode",
                default = true,
                enabled_func = function(plugin)
                    local f = plugin.settings:readSetting("features") or {}
                    return f.render_markdown ~= false
                end,
                help_text = _("Automatically detect RTL content and switch to RTL mode (right-aligned text + Plain Text). Activates when the latest response has more RTL than Latin characters. Disabling removes all automatic RTL adjustments. Grayed out when markdown is disabled."),
            },
        },
    }
end
