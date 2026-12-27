return function(_)
    -- Backup & Reset submenu
    return {
        id = "backup_and_reset",
        type = "submenu",
        text = _("Backup & Reset"),
        emoji = "💾",
        items = {
            {
                id = "create_backup",
                type = "action",
                text = _("Create Backup"),
                info_text = _("Create a backup of your settings, API keys, and custom content."),
                callback = "showCreateBackupDialog",
            },
            {
                id = "restore_backup",
                type = "action",
                text = _("Restore from Backup"),
                info_text = _("Restore settings from a previous backup."),
                callback = "showRestoreBackupDialog",
            },
            {
                id = "manage_backups",
                type = "action",
                text = _("View Backups"),
                info_text = _("View and manage existing backups."),
                callback = "showBackupListDialog",
                separator = true,
            },
            {
                id = "backup_settings_info",
                type = "header",
                text = _("Backups are stored in: koassistant_backups/"),
                separator = true,
            },
            -- Reset Settings submenu
            {
                id = "reset_settings",
                type = "submenu",
                text = _("Reset Settings..."),
                items = {
                    -- Quick: Settings only
                    {
                        id = "quick_reset_settings",
                        type = "action",
                        text = _("Quick: Settings only"),
                        help_text = _("Resets ALL settings in this menu to defaults:\n• Provider, model, temperature\n• Streaming, display, export settings\n• Dictionary & translation settings\n• Reasoning & debug settings\n• Language preferences\n\nKeeps: API keys, all actions, custom behaviors/domains, custom providers/models, gesture registrations, chat history."),
                        confirm = true,
                        confirm_text = _("Reset all settings to defaults?\n\nResets ALL settings in Settings menu:\n• Provider, model, temperature\n• Streaming, display, export settings\n• Dictionary & translation settings\n• Reasoning & debug settings\n• Language preferences\n\nKeeps: API keys, all actions, custom behaviors/domains, custom providers/models, gesture registrations, chat history."),
                        callback = "quickResetSettings",
                    },
                    -- Quick: Actions only
                    {
                        id = "quick_reset_actions",
                        type = "action",
                        text = _("Quick: Actions only"),
                        help_text = _("Resets all action-related settings:\n• Custom actions you created\n• Edits to built-in actions\n• Disabled actions (re-enables all)\n• All action menus (highlight, dictionary, quick actions, general, file browser)\n\nKeeps: All settings, API keys, custom behaviors/domains, custom providers/models, gesture registrations, chat history."),
                        confirm = true,
                        confirm_text = _("Reset all action settings?\n\nResets:\n• Custom actions you created\n• Edits to built-in actions\n• Disabled actions (re-enables all)\n• All action menus (highlight, dictionary, quick actions, general, file browser)\n\nKeeps: All settings, API keys, custom behaviors/domains, custom providers/models, gesture registrations, chat history."),
                        callback = "quickResetActions",
                    },
                    -- Quick: Fresh start
                    {
                        id = "quick_reset_fresh_start",
                        type = "action",
                        text = _("Quick: Fresh start"),
                        help_text = _("Resets everything except API keys and chat history:\n• All settings (provider, model, temperature, all toggles)\n• All actions (custom, edits, menus)\n• Custom behaviors & domains\n• Custom providers & models\n\nKeeps: API keys, gesture registrations, chat history only."),
                        confirm = true,
                        confirm_text = _("Fresh start?\n\nResets:\n• All settings (provider, model, temperature, all toggles)\n• All actions (custom, edits, menus)\n• Custom behaviors & domains\n• Custom providers & models\n\nKeeps: API keys, gesture registrations, chat history only."),
                        callback = "quickResetFreshStart",
                        separator = true,
                    },
                    -- Custom reset
                    {
                        id = "custom_reset",
                        type = "action",
                        text = _("Custom reset..."),
                        help_text = _("Opens a checklist to choose exactly what to reset:\n• Settings (all toggles and preferences)\n• Custom actions\n• Action edits\n• Action menus\n• Custom providers & models\n• Behaviors & domains\n• API keys (with warning)"),
                        callback = "showCustomResetDialog",
                        separator = true,
                    },
                    -- Clear chat history
                    {
                        id = "clear_chat_history",
                        type = "action",
                        text = _("Clear all chat history"),
                        help_text = _("Deletes all saved conversations across all books."),
                        confirm = true,
                        confirm_text = _("Delete all chat history?\n\nThis removes all saved conversations across all books.\n\nThis cannot be undone."),
                        callback = "clearAllChatHistory",
                    },
                },
            },
        },
    }
end
