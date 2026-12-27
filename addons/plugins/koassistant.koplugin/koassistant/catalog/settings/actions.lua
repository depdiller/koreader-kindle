return function(_, T, behaviorName)
    -- Actions & Prompts submenu
    return {
        id = "actions_and_prompts",
        type = "submenu",
        text = _("Actions & Prompts"),
        emoji = "🔧",
        items = {
            {
                id = "manage_actions",
                type = "action",
                text = _("Manage Actions"),
                callback = "showPromptsManager",
            },
            {
                id = "manage_behaviors",
                type = "action",
                text_func = function(plugin)
                    local f = plugin.settings:readSetting("features") or {}
                    local selected = f.selected_behavior or "standard"
                    local name = behaviorName(selected, f.custom_behaviors)
                    return T(_("Manage Behaviors (%1)"), name)
                end,
                callback = "showBehaviorManager",
                info_text = _("Select or create AI behavior styles that define how the AI communicates."),
            },
            {
                id = "manage_domains",
                type = "action",
                text = _("Manage Domains..."),
                callback = "showDomainManager",
                info_text = _("Manage knowledge domains. Domains are selected per-chat."),
            },
        },
    }
end
