return function(_, showMessage)
    local function restartNotice()
        showMessage(_("Please restart KOReader for this change to take effect."))
    end

    return {
        id = "koreader_integration",
        type = "submenu",
        text = _("KOReader Integration"),
        emoji = "🔌",
        items = {
            {
                id = "integration_info",
                type = "header",
                text = _("Control where KOAssistant appears in KOReader"),
            },
            {
                id = "show_in_file_browser",
                type = "toggle",
                text = _("Show in File Browser"),
                path = "features.show_in_file_browser",
                default = true,
                help_text = _("Add KOAssistant buttons to file browser context menus. Requires restart."),
                on_change = restartNotice,
            },
            {
                id = "show_koassistant_in_highlight",
                type = "toggle",
                text = _("Show in Highlight Menu"),
                path = "features.show_koassistant_in_highlight",
                default = true,
                help_text = _("Add main 'Chat/Action' button to highlight menu. Requires restart."),
                on_change = restartNotice,
            },
            {
                id = "show_quick_actions_in_highlight",
                type = "toggle",
                text = _("Show Highlight Quick Actions"),
                path = "features.show_quick_actions_in_highlight",
                default = true,
                help_text = _("Add action shortcuts (Explain, Translate, etc.) to highlight menu. Requires restart."),
                on_change = restartNotice,
            },
            {
                id = "show_in_dictionary_popup",
                type = "toggle",
                text = _("Show in Dictionary Popup"),
                path = "features.enable_dictionary_hook",
                default = true,
                help_text = _("Add AI buttons to KOReader's dictionary popup."),
            },
            {
                id = "show_in_gesture_menu",
                type = "toggle",
                text = _("Show in Gesture Menu"),
                separator = true,
                path = "features.show_in_gesture_menu",
                default = true,
                help_text = _("Register KOAssistant actions in KOReader's gesture dispatcher. Requires restart."),
                on_change = restartNotice,
            },
            {
                id = "recap_reminder_header",
                type = "header",
                text = _("Recap Reminder"),
            },
            {
                id = "enable_recap_reminder",
                type = "toggle",
                text = _("Remind to Recap on Book Open"),
                path = "features.enable_recap_reminder",
                default = false,
                help_text = _("Show a reminder to run Recap when you open a book you haven't read in a while."),
            },
            {
                id = "recap_reminder_days",
                type = "spinner",
                text = _("Days Before Reminder"),
                path = "features.recap_reminder_days",
                default = 7,
                min = 1,
                max = 90,
                step = 1,
                precision = "%d",
                help_text = _("Number of days since last reading before the reminder appears."),
                depends_on = { id = "enable_recap_reminder", value = true },
            },
        },
    }
end
