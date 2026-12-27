local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template

return function(AskGPT)
  -- Helper: Show manage custom models menu
  function AskGPT:showManageCustomModelsMenu(provider)
    local self_ref = self
    local custom_models = self:getCustomModels(provider)

    if #custom_models == 0 then
      UIManager:show(Notification:new{
        text = _("No custom models to manage"),
        timeout = 1.5,
      })
      return
    end

    local ButtonDialog = require("ui/widget/buttondialog")
    local ConfirmBox = require("ui/widget/confirmbox")
    local buttons = {}

    -- Add each custom model as a remove option
    for _idx, model in ipairs(custom_models) do
      local model_copy = model
      table.insert(buttons, {{
        text = T(_("Remove: %1"), model_copy),
        callback = function()
          UIManager:close(self_ref._manage_models_dialog)
          UIManager:show(ConfirmBox:new{
            text = T(_("Remove custom model '%1'?"), model_copy),
            ok_callback = function()
              self_ref:removeCustomModel(provider, model_copy)
              UIManager:show(Notification:new{
                text = T(_("Removed: %1"), model_copy),
                timeout = 1.5,
              })
            end,
          })
        end,
      }})
    end

    -- Add clear all option
    table.insert(buttons, {{
      text = _("Clear all custom models"),
      callback = function()
        UIManager:close(self_ref._manage_models_dialog)
        UIManager:show(ConfirmBox:new{
          text = T(_("Remove all %1 custom model(s) for %2?"), #custom_models, provider:gsub("^%l", string.upper)),
          ok_callback = function()
            local features = self_ref.settings:readSetting("features") or {}
            local current_model = features.model

            -- Check if current model is a custom one that will be removed
            local was_custom = self_ref:isCustomModel(provider, current_model)

            features.custom_models = features.custom_models or {}
            features.custom_models[provider] = {}

            -- If current model was custom, reset to effective default
            if was_custom then
              features.model = self_ref:getEffectiveDefaultModel(provider)
            end

            self_ref.settings:saveSetting("features", features)
            self_ref.settings:flush()
            self_ref:updateConfigFromSettings()

            UIManager:show(Notification:new{
              text = _("All custom models cleared"),
              timeout = 1.5,
            })
          end,
        })
      end,
    }})

    -- Cancel button
    table.insert(buttons, {{
      text = _("Cancel"),
      callback = function()
        UIManager:close(self_ref._manage_models_dialog)
      end,
    }})

    self._manage_models_dialog = ButtonDialog:new{
      title = T(_("Custom Models for %1"), provider:gsub("^%l", string.upper)),
      buttons = buttons,
    }
    UIManager:show(self._manage_models_dialog)
  end
end
