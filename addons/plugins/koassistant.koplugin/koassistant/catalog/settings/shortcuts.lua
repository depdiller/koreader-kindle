return function(_, T)
    return {
        -- Quick actions
        {
            id = "chat_about_book",
            type = "action",
            text = _("Book Chat/Action"),
            emoji = "💬",
            callback = "onKOAssistantBookChat",
            visible_func = function(plugin)
                return plugin.ui and plugin.ui.document ~= nil
            end,
        },
        {
            id = "new_general_chat",
            type = "action",
            text = _("General Chat/Action"),
            emoji = "🗨️",
            callback = "startGeneralChat",
        },
        {
            id = "chat_history",
            type = "action",
            text = _("Chat History"),
            emoji = "📜",
            callback = "showChatHistory",
        },
        {
            id = "browse_notebooks",
            type = "action",
            text = _("Browse Notebooks"),
            emoji = "📓",
            callback = "showNotebookBrowser",
        },
        {
            id = "browse_artifacts",
            type = "action",
            text = _("Browse Artifacts"),
            emoji = "\u{1F4E6}",
            callback = "showArtifactBrowser",
        },
        {
            id = "multi_book_actions",
            type = "action",
            text = _("Multi-Book Actions"),
            emoji = "\u{1F4DA}",
            callback = "showMultiBookPicker",
            separator = true,
        },

        -- Reading Features submenu (visible only when document is open)
        -- Items built dynamically from actions with in_reading_features flag
        {
            id = "reading_features",
            type = "submenu",
            text = _("Reading Features"),
            emoji = "📖",
            visible_func = function(plugin)
                return plugin.ui and plugin.ui.document ~= nil
            end,
            separator = true,
            callback = "buildReadingFeaturesMenu",
        },

        -- Provider, Model, Temperature (top-level)
        {
            id = "provider",
            type = "submenu",
            emoji = "🔗",
            text_func = function(plugin)
                local f = plugin.settings:readSetting("features") or {}
                local provider = f.provider or "anthropic"
                return T(_("Provider: %1"), plugin:getProviderDisplayName(provider))
            end,
            callback = "buildProviderMenu",
        },
        {
            id = "model",
            type = "submenu",
            emoji = "🤖",
            text_func = function(plugin)
                return T(_("Model: %1"), plugin:getCurrentModel())
            end,
            callback = "buildModelMenu",
        },
        {
            id = "api_keys",
            type = "submenu",
            text = _("API Keys"),
            emoji = "🔑",
            callback = "buildApiKeysMenu",
        },
        {
            id = "temperature",
            type = "spinner",
            text = _("Temperature"),
            emoji = "🌡️",
            path = "features.default_temperature",
            default = 0.7,
            min = 0,
            max = 2,
            step = 0.1,
            precision = "%.1f",
            info_text = _("Range: 0.0-2.0 (Anthropic max 1.0)\nLower = focused, deterministic\nHigher = creative, varied"),
            separator = true,
        },
    }
end
