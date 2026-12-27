return function(_, T, dataDir)
    -- Notebook Settings submenu
    return {
        id = "notebooks",
        type = "submenu",
        text = _("Notebook Settings"),
        emoji = "📓",
        items = {
            {
                id = "browse_notebooks",
                type = "action",
                text = _("Browse Notebooks..."),
                callback = "showNotebookBrowser",
                separator = true,
            },
            {
                id = "notebook_content_format",
                type = "dropdown",
                text = _("Content Format"),
                path = "features.notebook_content_format",
                default = "full_qa",
                options = {
                    { value = "response", label = _("Response only") },
                    { value = "qa", label = _("Q&A") },
                    { value = "full_qa", label = _("Full Q&A (recommended)") },
                },
                help_text = _("What to include when saving to notebook.\nFull Q&A includes all context messages + highlighted text + question + response."),
            },
            {
                id = "notebook_viewer",
                type = "dropdown",
                text = _("Viewer Mode"),
                path = "features.notebook_viewer",
                default = "chatviewer",
                options = {
                    { value = "chatviewer", label = _("Chat Viewer") },
                    { value = "reader", label = _("KOReader") },
                },
                help_text = _("Chat Viewer shows notebook with editing and export buttons. KOReader opens as a full document with navigation."),
                separator = true,
            },
            -- Save Location
            {
                id = "notebook_save_location_dropdown",
                type = "dropdown",
                text = _("Save Location"),
                path = "features.notebook_save_location",
                default = "sidecar",
                options = {
                    { value = "sidecar", label = _("Alongside book") },
                    { value = "central", label = _("KOAssistant notebooks folder") },
                    { value = "custom", label = _("Custom folder") },
                },
                help_text = function(plugin)
                    local central = dataDir() .. "/koassistant_notebooks"
                    local f = plugin.settings:readSetting("features") or {}
                    local custom = f.notebook_custom_path
                    if custom and custom ~= "" then
                        return T(_("Where to save notebook files.\n\nAlongside book: in the book's sidecar directory (current default).\n\nKOAssistant notebooks folder:\n%1\n\nCustom folder:\n%2"), central, custom)
                    end
                    return T(_("Where to save notebook files.\n\nAlongside book: in the book's sidecar directory (current default).\n\nKOAssistant notebooks folder:\n%1\n\nCustom folder: choose your own location (e.g. an Obsidian vault)."), central)
                end,
                on_change = function(new_value, plugin, old_value)
                    -- Re-selecting custom when already on custom: just reopen picker (no migration)
                    if new_value == "custom" and old_value == "custom" then
                        plugin:showNotebookPathPicker()  -- no revert_to = picker only
                        return
                    end
                    if new_value == old_value then return end
                    -- Revert immediately — setting only commits after migration
                    local features = plugin.settings:readSetting("features") or {}
                    features.notebook_save_location = old_value or "sidecar"
                    plugin.settings:saveSetting("features", features)
                    plugin:updateConfigFromSettings()

                    if new_value == "custom" then
                        -- Pick folder first, then migration is offered on confirm
                        plugin:showNotebookPathPicker(old_value or "sidecar")
                    else
                        -- Direct switch — offer migration
                        plugin:offerNotebookMigration(old_value or "sidecar", new_value)
                    end
                end,
                separator = true,
            },
            {
                id = "show_notebook_in_file_browser",
                type = "toggle",
                text = _("Show in file browser menu"),
                path = "features.show_notebook_in_file_browser",
                default = true,
                help_text = _("Show 'Notebook' button when long-pressing books in the file browser."),
            },
            {
                id = "notebook_button_require_existing",
                type = "toggle",
                text = _("Only for books with notebooks"),
                path = "features.notebook_button_require_existing",
                default = true,
                depends_on = { id = "show_notebook_in_file_browser", value = true },
                help_text = _("Only show button if notebook already exists. Disable to allow creating new notebooks from file browser."),
            },
        },
    }
end
