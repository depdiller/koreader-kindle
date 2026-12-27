return function(_, bypassLabel)
    -- Highlight Settings
    return {
        id = "highlight_settings",
        type = "submenu",
        text = _("Highlight Settings"),
        emoji = "✏️",
        items = {
            {
                id = "highlight_bypass_enabled",
                type = "toggle",
                text = _("Enable Highlight Bypass"),
                path = "features.highlight_bypass_enabled",
                default = false,
                help_text = _("Immediately trigger an action when text is selected, skipping the highlight menu. Can also be toggled via gesture."),
            },
            {
                id = "highlight_bypass_action",
                type = "submenu",
                text_func = function(plugin)
                    local f = plugin.settings:readSetting("features") or {}
                    local action_id = f.highlight_bypass_action or "translate"
                    return bypassLabel(action_id)
                end,
                callback = "buildHighlightBypassActionMenu",
                help_text = _("Action to trigger when highlight bypass is enabled"),
            },
            {
                id = "highlight_menu_actions",
                type = "action",
                text = _("Highlight Menu Actions"),
                callback = "showHighlightMenuManager",
                help_text = _("Choose which actions appear in the highlight menu (requires restart)"),
            },
        },
    }
end
