return function(_, T, dataDir)
    -- Chat & Export submenu
    return {
        id = "chat_settings",
        type = "submenu",
        text = _("Chat & Export Settings"),
        emoji = "💬",
        items = {
            {
                id = "auto_save_all_chats",
                type = "toggle",
                text = _("Auto-save All Chats"),
                path = "features.auto_save_all_chats",
                default = true,
            },
            {
                id = "auto_save_chats",
                type = "toggle",
                text = _("Auto-save Continued Chats"),
                path = "features.auto_save_chats",
                default = true,
                depends_on = { id = "auto_save_all_chats", value = false },
                separator = true,
            },
            -- Streaming sub-menu
            {
                id = "streaming_settings",
                type = "submenu",
                text = _("Streaming"),
                items = {
                    {
                        id = "enable_streaming",
                        type = "toggle",
                        text = _("Enable Streaming"),
                        path = "features.enable_streaming",
                        default = true,
                    },
                    {
                        id = "stream_auto_scroll",
                        type = "toggle",
                        text = _("Auto-scroll Streaming"),
                        path = "features.stream_auto_scroll",
                        default = true,
                        depends_on = { id = "enable_streaming", value = true },
                    },
                    {
                        id = "stream_page_scroll",
                        type = "toggle",
                        text = _("Page-based Scroll (e-ink)"),
                        path = "features.stream_page_scroll",
                        default = true,
                        depends_on = {
                            { id = "enable_streaming", value = true },
                            { id = "stream_auto_scroll", value = true },
                        },
                        help_text = _("Stream text into empty page space instead of scrolling from the bottom. Reduces full-screen refreshes on e-ink. Disable for continuous bottom-scrolling."),
                    },
                    {
                        id = "large_stream_dialog",
                        type = "toggle",
                        text = _("Large Stream Dialog"),
                        path = "features.large_stream_dialog",
                        default = true,
                        depends_on = { id = "enable_streaming", value = true },
                    },
                    {
                        id = "stream_poll_interval",
                        type = "spinner",
                        text = _("Stream Poll Interval (ms)"),
                        path = "features.stream_poll_interval",
                        default = 125,
                        min = 25,
                        max = 1000,
                        step = 25,
                        precision = "%d",
                        info_text = _("How often to check for new stream data.\nLower = snappier but uses more battery."),
                        depends_on = { id = "enable_streaming", value = true },
                    },
                    {
                        id = "stream_display_interval",
                        type = "spinner",
                        text = _("Display Refresh Interval (ms)"),
                        path = "features.stream_display_interval",
                        default = 250,
                        min = 100,
                        max = 500,
                        step = 50,
                        precision = "%d",
                        info_text = _("How often to refresh the display during streaming.\nHigher = better performance on slower devices."),
                        depends_on = { id = "enable_streaming", value = true },
                    },
                },
            },
            {
                id = "scroll_to_last_message",
                type = "toggle",
                text = _("Scroll to Last Message (Experimental)"),
                path = "features.scroll_to_last_message",
                default = false,
                help_text = _("When resuming or replying to a chat, try to scroll so your last question is visible. When off, shows top for new chats and bottom for replies."),
                separator = true,
            },
            require("koassistant.catalog.settings.content")(_),
            -- Save Location
            {
                id = "export_save_directory",
                type = "dropdown",
                text = _("Save Location"),
                path = "features.export_save_directory",
                default = "exports_folder",
                options = {
                    { value = "exports_folder", label = _("KOAssistant exports folder") },
                    { value = "custom", label = _("Custom folder") },
                    { value = "ask", label = _("Ask every time") },
                },
                help_text = function(plugin)
                    local default_path = dataDir() .. "/koassistant_exports"
                    local f = plugin.settings:readSetting("features") or {}
                    local custom = f.export_custom_path
                    if custom and custom ~= "" then
                        return T(_("Where to save exported chat files. Creates subfolders for book/general/multi-book chats.\n\nDefault folder:\n%1\n\nCustom folder:\n%2"), default_path, custom)
                    end
                    return T(_("Where to save exported chat files. Creates subfolders for book/general/multi-book chats.\n\nDefault folder:\n%1"), default_path)
                end,
                on_change = function(new_value, plugin, old_value)
                    if new_value == "custom" then
                        -- Re-selecting custom when already on custom: just reopen picker (no revert needed)
                        if old_value == "custom" then
                            plugin:showExportPathPicker()
                        else
                            plugin:showExportPathPicker(true)  -- revert_on_cancel
                        end
                    end
                end,
            },
            {
                id = "export_book_to_book_folder",
                type = "toggle",
                text = _("Save book chats alongside books"),
                path = "features.export_book_to_book_folder",
                default = false,
                help_text = _("When enabled, book chats are saved to a 'chats' subfolder next to the book file instead of the central location."),
            },
        },
    }
end
