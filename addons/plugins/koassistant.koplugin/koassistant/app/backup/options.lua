local _ = require("koassistant_gettext")

return function(AskGPT)
  local choices = require("koassistant.app.backup.choices")

  local function restoreSelection(contents, state)
    if state then
      return {
        restore_settings = state.restore_settings,
        restore_api_keys = state.restore_api_keys,
        restore_configs = state.restore_configs,
        restore_content = state.restore_content,
        restore_chats = state.restore_chats,
        merge_mode = state.merge_mode,
      }
    end
    return {
      restore_settings = contents.settings or false,
      restore_api_keys = contents.api_keys or false,
      restore_configs = contents.config_files or false,
      restore_content = contents.domains or contents.behaviors or false,
      restore_chats = contents.chats or false,
      merge_mode = false,
    }
  end

  function AskGPT:_showRestoreOptionsDialog(backup_manager, backup, manifest, state)
    local contents = manifest.contents
    local selection = restoreSelection(contents, state)
    local _buttons, toggle, show = choices(selection, function(changed)
      self:_showRestoreOptionsDialog(backup_manager, backup, manifest, changed)
    end, function(selected)
      self:_performRestore(backup_manager, backup, selected)
    end)

    toggle("restore_settings", selection.restore_settings and _("Settings: ✓ Restore") or _("Settings: ✗ Skip"),
        contents.settings)
    toggle("restore_api_keys", selection.restore_api_keys and _("API Keys: ✓ Restore") or _("API Keys: ✗ Skip"),
        contents.api_keys)
    toggle("restore_configs", selection.restore_configs and _("Config Files: ✓ Restore") or _("Config Files: ✗ Skip"),
        contents.config_files)
    toggle("restore_content", selection.restore_content and _("Domains & Behaviors: ✓ Restore") or _("Domains & Behaviors: ✗ Skip"),
        contents.domains or contents.behaviors)
    toggle("restore_chats", selection.restore_chats and _("Chat History: ✓ Restore") or _("Chat History: ✗ Skip"),
        contents.chats)
    toggle("merge_mode", selection.merge_mode and _("Mode: Merge with existing") or _("Mode: Replace existing"))
    show(_("What to restore:"), _("Restore Now"))
  end
end
