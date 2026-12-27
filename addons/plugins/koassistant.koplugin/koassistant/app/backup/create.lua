local _ = require("koassistant_gettext")

return function(AskGPT)
  local choices = require("koassistant.app.backup.choices")

  -- Show create backup dialog
  function AskGPT:showCreateBackupDialog()
    local BackupManager = require("koassistant_backup_manager")
    local backup_manager = BackupManager:new()

    -- Go straight to options dialog with default states
    self:_showBackupOptionsDialog(backup_manager, "", {
      include_settings = true,
      include_api_keys = false,
      include_configs = true,
      include_content = true,
      include_chats = false,
    })
  end

  -- Show backup options dialog (internal helper)
  function AskGPT:_showBackupOptionsDialog(backup_manager, notes, state)
    local options = {
      include_settings = state.include_settings,
      include_api_keys = state.include_api_keys,
      include_configs = state.include_configs,
      include_content = state.include_content,
      include_chats = state.include_chats,
    }
    local buttons, toggle, show = choices(options, function(changed)
      self:_showBackupOptionsDialog(backup_manager, notes, changed)
    end, function(selected)
      selected.notes = notes
      self:_performBackup(backup_manager, selected)
    end)

    buttons[1] = {{ text = _("Core Settings: ✓ Included"), enabled = false }}
    toggle("include_api_keys", options.include_api_keys and _("API Keys: ✓ Include (⚠ Sensitive)") or _("API Keys: ✗ Exclude"))
    toggle("include_configs", options.include_configs and _("Config Files: ✓ Include") or _("Config Files: ✗ Exclude"))
    toggle("include_content", options.include_content and _("Domains & Behaviors: ✓ Include") or _("Domains & Behaviors: ✗ Exclude"))
    toggle("include_chats", options.include_chats and _("Chat History: ✓ Include") or _("Chat History: ✗ Exclude"))
    show(_("What to include in backup:"), _("Create Backup"))
  end
end
