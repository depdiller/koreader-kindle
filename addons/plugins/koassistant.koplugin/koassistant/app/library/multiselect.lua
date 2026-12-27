local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local FileManager = require("apps/filemanager/filemanager")
local logger = require("logger")

return function(AskGPT)
  -- Generate button for multi-select plus dialog
  function AskGPT:genMultipleKOAssistantButton(close_dialog_toggle_select_mode_callback, button_disabled, selected_files)
    return {
      {
        text = _("Compare with KOAssistant"),
        enabled = not button_disabled,
        callback = function()
          -- Capture selected files before closing dialog
          local files_to_compare = selected_files or (FileManager.instance and FileManager.instance.selected_files)
          if files_to_compare then
            -- Make a copy of selected files since they may be cleared after dialog closes
            local files_copy = {}
            for file, val in pairs(files_to_compare) do
              files_copy[file] = val
            end
            -- Close the multi-select dialog first
            local dialog = UIManager:getTopmostVisibleWidget()
            if dialog then
              UIManager:close(dialog)
            end
            -- Don't toggle select mode yet - let the comparison finish first
            -- Schedule the comparison to run after dialog closes
            UIManager:scheduleIn(0.1, function()
              self:compareSelectedBooks(files_copy)
            end)
          else
            logger.error("KOAssistant: No selected files found for comparison")
            UIManager:show(InfoMessage:new{
              text = _("No files selected for comparison"),
            })
          end
        end,
      },
    }
  end
end
