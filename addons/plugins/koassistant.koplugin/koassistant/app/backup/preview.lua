local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local Constants = require("koassistant_constants")

return function(AskGPT)
  -- Show restore backup dialog
  function AskGPT:showRestoreBackupDialog()
    local BackupManager = require("koassistant_backup_manager")
    local backup_manager = BackupManager:new()

    -- List available backups
    local backups = backup_manager:listBackups()

    if #backups == 0 then
      local InfoMessage = require("ui/widget/infomessage")
      UIManager:show(InfoMessage:new{
        text = _("No backups found.\n\nCreate a backup first using:\nSettings → Backup & Reset → Create Backup"),
        timeout = 5,
      })
      return
    end

    -- Show backup selection dialog
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local buttons = {}

    for _idx, backup in ipairs(backups) do
      local backup_info = backup.name
      if backup.manifest then
        backup_info = backup_info .. "\n" .. backup.manifest.created_date
      end
      backup_info = backup_info .. "\n" .. backup_manager:_formatSize(backup.size)

      if backup.is_restore_point then
        local enable_emoji = self.configuration.features.enable_emoji_icons == true
        backup_info = Constants.getEmojiText("🔄", backup_info, enable_emoji) .. " (" .. _("Restore Point") .. ")"
      end

      table.insert(buttons, {
        {
          text = backup_info,
          callback = function()
            UIManager:close(dialog)
            self:_showRestorePreviewDialog(backup_manager, backup)
          end,
        },
      })
    end

    dialog = ButtonDialog:new{
      title = T(_("Select backup to restore\n\nTotal: %1 backup(s)"), #backups),
      buttons = buttons,
    }
    UIManager:show(dialog)
  end

  -- Show restore preview dialog (internal helper)
  function AskGPT:_showRestorePreviewDialog(backup_manager, backup)
    local InfoMessage = require("ui/widget/infomessage")

    -- Validate backup
    local validation = backup_manager:validateBackup(backup.path)

    if not validation.valid then
      UIManager:show(InfoMessage:new{
        text = T(_("Invalid backup:\n\n%1"), table.concat(validation.errors, "\n")),
        timeout = 5,
      })
      return
    end

    local manifest = validation.manifest

    -- Build preview text
    local preview = T(_("Backup: %1\n\nCreated: %2\nPlugin version: %3\n\nContents:"),
      backup.name,
      manifest.created_date or "Unknown",
      manifest.plugin_version or "Unknown")

    local contents = {}
    if manifest.contents.settings then table.insert(contents, "• " .. _("Settings")) end
    if manifest.contents.api_keys then
      table.insert(contents, "• " .. _("API Keys"))
    else
      table.insert(contents, "• ⚠ " .. _("No API keys"))
    end
    if manifest.contents.config_files then table.insert(contents, "• " .. _("Config Files")) end
    -- Show domains and behaviors together
    if manifest.contents.domains or manifest.contents.behaviors then
      local content_parts = {}
      if manifest.counts and manifest.counts.domains then
        table.insert(content_parts, T(_("%1 domains"), manifest.counts.domains))
      else
        table.insert(content_parts, _("domains"))
      end
      if manifest.counts and manifest.counts.behaviors then
        table.insert(content_parts, T(_("%1 behaviors"), manifest.counts.behaviors))
      else
        table.insert(content_parts, _("behaviors"))
      end
      table.insert(contents, "• " .. table.concat(content_parts, ", "))
    end
    if manifest.contents.chats then
      if manifest.counts and manifest.counts.chats then
        table.insert(contents, "• " .. T(_("%1 chats"), manifest.counts.chats))
      else
        table.insert(contents, "• " .. _("Chat history"))
      end
    end

    if #contents > 0 then
      preview = preview .. "\n" .. table.concat(contents, "\n")
    end

    -- Add warnings
    if #validation.warnings > 0 then
      preview = preview .. "\n\n⚠ " .. _("Warnings:") .. "\n• " .. table.concat(validation.warnings, "\n• ")
    end

    -- Show preview with restore button
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    dialog = ButtonDialog:new{
      title = preview,
      buttons = {
        {
          {
            text = _("Cancel"),
            callback = function()
              UIManager:close(dialog)
            end,
          },
          {
            text = _("Restore →"),
            callback = function()
              UIManager:close(dialog)
              self:_showRestoreOptionsDialog(backup_manager, backup, manifest)
            end,
          },
        },
      },
    }
    UIManager:show(dialog)
  end
end
