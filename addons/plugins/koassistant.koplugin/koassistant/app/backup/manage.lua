local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local Constants = require("koassistant_constants")

return function(AskGPT)
  -- Show backup list dialog
  function AskGPT:showBackupListDialog()
    local BackupManager = require("koassistant_backup_manager")
    local backup_manager = BackupManager:new()

    -- Clean up old restore points first
    backup_manager:cleanupOldRestorePoints()

    -- List available backups
    local backups = backup_manager:listBackups()

    if #backups == 0 then
      local InfoMessage = require("ui/widget/infomessage")
      UIManager:show(InfoMessage:new{
        text = _("No backups found."),
        timeout = 3,
      })
      return
    end

    -- Calculate total size
    local total_size = 0
    for _idx, backup in ipairs(backups) do
      total_size = total_size + backup.size
    end

    -- Show backup list
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local buttons = {}

    for _idx, backup in ipairs(backups) do
      local backup_info = backup.name
      if backup.manifest then
        backup_info = backup_info .. "\n" .. backup.manifest.created_date
      end
      backup_info = backup_info .. " • " .. backup_manager:_formatSize(backup.size)

      if backup.is_restore_point then
        local enable_emoji = self.configuration.features.enable_emoji_icons == true
        backup_info = Constants.getEmojiText("🔄", backup_info, enable_emoji)
      end

      table.insert(buttons, {
        {
          text = backup_info,
          callback = function()
            UIManager:close(dialog)
            self:_showBackupActionsDialog(backup_manager, backup)
          end,
        },
      })
    end

    dialog = ButtonDialog:new{
      title = T(_("Backups (%1)\n\nTotal size: %2"), #backups, backup_manager:_formatSize(total_size)),
      buttons = buttons,
    }
    UIManager:show(dialog)
  end

  -- Show backup actions dialog (internal helper)
  function AskGPT:_showBackupActionsDialog(backup_manager, backup)
    local ButtonDialog = require("ui/widget/buttondialog")

    local dialog
    dialog = ButtonDialog:new{
      title = backup.name,
      buttons = {
        {
          {
            text = _("Info"),
            callback = function()
              UIManager:close(dialog)

              -- Show backup info
              local validation = backup_manager:validateBackup(backup.path)
              if validation.valid then
                self:_showRestorePreviewDialog(backup_manager, backup)
              else
                local InfoMessage = require("ui/widget/infomessage")
                UIManager:show(InfoMessage:new{
                  text = T(_("Invalid backup:\n\n%1"), table.concat(validation.errors, "\n")),
                  timeout = 5,
                })
              end
            end,
          },
        },
        {
          {
            text = _("Restore"),
            callback = function()
              UIManager:close(dialog)
              self:_showRestorePreviewDialog(backup_manager, backup)
            end,
          },
        },
        {
          {
            text = _("Delete"),
            callback = function()
              UIManager:close(dialog)

              -- Confirm deletion
              local ConfirmBox = require("ui/widget/confirmbox")
              local confirm = ConfirmBox:new{
                text = T(_("Delete backup?\n\n%1\n\nThis cannot be undone."), backup.name),
                ok_text = _("Delete"),
                ok_callback = function()
                  local result = backup_manager:deleteBackup(backup.path)

                  if result.success then
                    local Notification = require("ui/widget/notification")
                    UIManager:show(Notification:new{
                      text = _("Backup deleted"),
                      timeout = 2,
                    })

                    -- Refresh backup list
                    self:showBackupListDialog()
                  else
                    local InfoMessage = require("ui/widget/infomessage")
                    UIManager:show(InfoMessage:new{
                      text = T(_("Failed to delete backup:\n\n%1"), result.error or _("Unknown error")),
                      timeout = 3,
                    })
                  end
                end,
              }
              UIManager:show(confirm)
            end,
          },
        },
      },
    }
    UIManager:show(dialog)
  end
end
