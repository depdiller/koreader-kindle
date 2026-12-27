local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template

return function(self_ref, provider, provider_display_name, model, is_custom)
  return function()
    local ButtonDialog = require("ui/widget/buttondialog")
    local current_user_default = self_ref:getUserDefaultModel(provider)
    local buttons = {}

    -- Option to set as default (if not already user default)
    if model ~= current_user_default then
      table.insert(buttons, {{
        text = T(_("Set as default for %1"), provider_display_name),
        callback = function()
          UIManager:close(self_ref._model_hold_dialog)
          self_ref:setUserDefaultModel(provider, model)
          UIManager:show(Notification:new{
            text = T(_("Default for %1: %2"), provider_display_name, model),
            timeout = 1.5,
          })
        end,
      }})
    end

    -- Option to clear custom default (if this is the user default)
    if current_user_default and model == current_user_default then
      table.insert(buttons, {{
        text = _("Clear custom default"),
        callback = function()
          UIManager:close(self_ref._model_hold_dialog)
          self_ref:clearUserDefaultModel(provider)
          UIManager:show(Notification:new{
            text = T(_("Cleared custom default for %1"), provider_display_name),
            timeout = 1.5,
          })
        end,
      }})
    end

    -- Option to remove custom model
    if is_custom then
      table.insert(buttons, {{
        text = _("Remove custom model"),
        callback = function()
          UIManager:close(self_ref._model_hold_dialog)
          local ConfirmBox = require("ui/widget/confirmbox")
          UIManager:show(ConfirmBox:new{
            text = T(_("Remove custom model '%1'?"), model),
            ok_callback = function()
              self_ref:removeCustomModel(provider, model)
              UIManager:show(Notification:new{
                text = T(_("Removed: %1"), model),
                timeout = 1.5,
              })
            end,
          })
        end,
      }})
    end

    -- Cancel button
    table.insert(buttons, {{
      text = _("Cancel"),
      callback = function()
        UIManager:close(self_ref._model_hold_dialog)
      end,
    }})

    if #buttons > 1 then  -- More than just cancel
      self_ref._model_hold_dialog = ButtonDialog:new{
        buttons = buttons,
      }
      UIManager:show(self_ref._model_hold_dialog)
    end
  end
end
