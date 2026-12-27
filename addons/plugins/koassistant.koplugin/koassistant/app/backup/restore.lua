local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local T = require("ffi/util").template

return function(AskGPT)
  -- Perform restore (internal helper)
  function AskGPT:_performRestore(backup_manager, backup, options)
    local InfoMessage = require("ui/widget/infomessage")
    local ConfirmBox = require("ui/widget/confirmbox")

    -- Show confirmation
    local confirm = ConfirmBox:new{
      text = _("Restore from backup?\n\n⚠ A restore point will be created automatically.\n\n⚠ KOReader should be restarted after restore for changes to take full effect."),
      ok_text = _("Restore"),
      ok_callback = function()
        -- Show progress
        local progress_msg = InfoMessage:new{
          text = _("Restoring backup...\n\nThis may take a moment."),
        }
        UIManager:show(progress_msg)
        UIManager:forceRePaint()

        -- Perform restore
        local result = backup_manager:restoreBackup(backup.path, options)

        UIManager:close(progress_msg)

        if result.success then
          -- Show success with restart option
          local ButtonDialog = require("ui/widget/buttondialog")
          local success_text = _("Restore completed successfully!\n\nIt's recommended to restart KOReader for all changes to take effect.")

          if #result.warnings > 0 then
            success_text = success_text .. "\n\n⚠ " .. _("Warnings:") .. "\n• " .. table.concat(result.warnings, "\n• ")
          end

          local dialog
          dialog = ButtonDialog:new{
            title = success_text,
            buttons = {
              {
                {
                  text = _("OK"),
                  callback = function()
                    UIManager:close(dialog)
                  end,
                },
                {
                  text = _("Restart Now"),
                  callback = function()
                    UIManager:close(dialog)
                    -- Trigger restart
                    UIManager:restartKOReader()
                  end,
                },
              },
            },
          }
          UIManager:show(dialog)
        else
          -- Show error
          UIManager:show(InfoMessage:new{
            text = T(_("Restore failed:\n\n%1"), result.error or _("Unknown error")),
            timeout = 5,
          })
        end
      end,
    }
    UIManager:show(confirm)
  end
end
