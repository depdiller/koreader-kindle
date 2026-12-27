return function(_, T, getModelList)
    -- Advanced submenu
    return {
        id = "advanced",
        type = "submenu",
        text = _("Advanced"),
        emoji = "⚙️",
        items = {
            require("koassistant.catalog.settings.reasoning")(_, T, getModelList),
            -- Web Search submenu
            {
                id = "web_search_submenu",
                type = "submenu",
                text = _("Web Search"),
                items = {
                    {
                        type = "info",
                        text = _("Supported: Anthropic, Gemini, OpenRouter"),
                    },
                    {
                        id = "enable_web_search",
                        type = "toggle",
                        text = _("Enable Web Search"),
                        help_text = _("Allow AI to search the web for current information.\n\nSupported providers:\n• Anthropic (Claude)\n• Gemini\n• OpenRouter (all models)\n\nPerplexity always searches the web (no toggle needed).\n\nOther providers ignore this setting.\n\nIncreases token usage/cost."),
                        path = "features.enable_web_search",
                        default = false,
                    },
                    {
                        id = "web_search_max_uses",
                        type = "spinner",
                        text = _("Max Searches per Query"),
                        help_text = _("Maximum number of web searches per query (1-10).\nApplies to Anthropic only.\nGemini decides search count automatically."),
                        path = "features.web_search_max_uses",
                        default = 5,
                        min = 1,
                        max = 10,
                        step = 1,
                        precision = "%d",
                        depends_on = { id = "enable_web_search", value = true },
                        separator = true,
                    },
                    {
                        id = "show_web_search_indicator",
                        type = "toggle",
                        text = _("Show Indicator in Chat"),
                        help_text = _("Show '*[Web search was used]*' indicator in chat when web search is used.\n\nStreaming indicator ('Searching the web...') is always shown."),
                        path = "features.show_web_search_indicator",
                        default = true,
                    },
                },
            },
            -- Provider-specific settings
            {
                id = "provider_settings",
                type = "submenu",
                text = _("Provider Settings"),
                items = {
                    {
                        id = "zai_region",
                        type = "radio",
                        text_func = function(plugin)
                            local f = plugin.settings:readSetting("features") or {}
                            local region = f.zai_region or "international"
                            local labels = {
                                international = _("International"),
                                china = _("China"),
                            }
                            return T(_("Z.AI Region: %1"), labels[region] or region)
                        end,
                        help_text = _("Select the Z.AI API endpoint.\n\nThe same API key works on both endpoints:\n- International: api.z.ai\n- China: open.bigmodel.cn"),
                        path = "features.zai_region",
                        default = "international",
                        options = {
                            { value = "international", text = _("International (api.z.ai)") },
                            { value = "china", text = _("China (open.bigmodel.cn)") },
                        },
                    },
                    {
                        id = "qwen_region",
                        type = "radio",
                        text_func = function(plugin)
                            local f = plugin.settings:readSetting("features") or {}
                            local region = f.qwen_region or "international"
                            local labels = {
                                international = _("International"),
                                china = _("China"),
                                us = _("US"),
                            }
                            return T(_("Qwen Region: %1"), labels[region] or region)
                        end,
                        help_text = _("Select your Alibaba Cloud region.\n\nAPI keys are region-specific and NOT interchangeable:\n- International: Singapore (dashscope-intl)\n- China: Beijing (dashscope)\n- US: Virginia (dashscope-us)"),
                        path = "features.qwen_region",
                        default = "international",
                        options = {
                            { value = "international", text = _("International (Singapore)") },
                            { value = "china", text = _("China (Beijing)") },
                            { value = "us", text = _("US (Virginia)") },
                        },
                    },
                },
            },
            {
                id = "debug",
                type = "toggle",
                text = _("Console Debug"),
                help_text = _("Enable console/terminal debug logging (for developers)"),
                path = "features.debug",
                default = false,
            },
            {
                id = "show_debug_in_chat",
                type = "toggle",
                text = _("Show Debug in Chat"),
                help_text = _("Display debug information in chat viewer"),
                path = "features.show_debug_in_chat",
                default = false,
            },
            {
                id = "debug_display_level",
                type = "radio",
                text_func = function(plugin)
                    local f = plugin.settings:readSetting("features") or {}
                    local level = f.debug_display_level or "names"
                    local labels = { minimal = _("Minimal"), names = _("Names"), full = _("Full") }
                    return T(_("Debug Detail Level: %1"), labels[level] or level)
                end,
                path = "features.debug_display_level",
                default = "names",
                depends_on = { id = "show_debug_in_chat", value = true },
                separator = true,
                options = {
                    { value = "minimal", text = _("Minimal (user input only)") },
                    { value = "names", text = _("Names (config summary)") },
                    { value = "full", text = _("Full (system blocks)") },
                },
            },
            {
                id = "debug_truncate_content",
                type = "toggle",
                text = _("Truncate Large Content (debug)"),
                help_text = _("Truncate long content (book text, cached responses) in debug output. Shows first and last ~1500 characters with truncation notice."),
                path = "features.debug_truncate_content",
                default = true,
                depends_on = { id = "debug", value = true },
                separator = true,
            },
            {
                id = "test_connection",
                type = "action",
                text = _("Test Connection"),
                callback = "testProviderConnection",
            },
        },
    }
end
