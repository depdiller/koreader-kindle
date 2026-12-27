local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template

return function(AskGPT)
  -- Helper: Show menu to manage custom providers
  function AskGPT:showManageCustomProvidersMenu()
    local self_ref = self
    local custom_providers = self:getCustomProviders()

    if #custom_providers == 0 then
      UIManager:show(Notification:new{
        text = _("No custom providers to manage"),
        timeout = 1.5,
      })
      return
    end

    local ButtonDialog = require("ui/widget/buttondialog")
    local ConfirmBox = require("ui/widget/confirmbox")
    local buttons = {}

    -- Add each custom provider as an option
    for _idx, cp in ipairs(custom_providers) do
      local cp_copy = cp
      table.insert(buttons, {{
        text = T(_("Edit: %1"), cp_copy.name),
        callback = function()
          UIManager:close(self_ref._manage_providers_dialog)
          self_ref:showEditCustomProviderDialog(cp_copy)
        end,
      }})
    end

    table.insert(buttons, {{
      text = T(_("Remove all (%1)"), #custom_providers),
      callback = function()
        UIManager:close(self_ref._manage_providers_dialog)
        UIManager:show(ConfirmBox:new{
          text = T(_("Remove all %1 custom provider(s)?\n\nThis will also remove their custom models and API keys."), #custom_providers),
          ok_callback = function()
            local features = self_ref.settings:readSetting("features") or {}

            -- Reset provider if current is custom
            if self_ref:isCustomProvider(features.provider) then
              features.provider = "anthropic"
              features.model = nil
            end

            -- Clear all custom provider data
            local old_providers = features.custom_providers or {}
            for _idx, cp in ipairs(old_providers) do
              -- Remove custom models for this provider
              if features.custom_models and features.custom_models[cp.id] then
                features.custom_models[cp.id] = nil
              end
              -- Remove API key
              if features.api_keys and features.api_keys[cp.id] then
                features.api_keys[cp.id] = nil
              end
            end

            features.custom_providers = {}
            self_ref.settings:saveSetting("features", features)
            self_ref.settings:flush()
            self_ref:updateConfigFromSettings()

            UIManager:show(Notification:new{
              text = _("All custom providers removed"),
              timeout = 1.5,
            })
          end,
        })
      end,
    }})

    table.insert(buttons, {{
      text = _("Close"),
      callback = function()
        UIManager:close(self_ref._manage_providers_dialog)
      end,
    }})

    self._manage_providers_dialog = ButtonDialog:new{
      title = _("Manage Custom Providers"),
      buttons = buttons,
    }
    UIManager:show(self._manage_providers_dialog)
  end
end
