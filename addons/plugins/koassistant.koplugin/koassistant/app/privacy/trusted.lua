local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template

return function(AskGPT)
  local function providers(self, f)
    -- Build list of all available providers (built-in + custom)
    local all_providers = {}

    -- Built-in providers
    local Defaults = require("koassistant_api.defaults")
    for provider_id, _info in pairs(Defaults.ProviderDefaults) do
      table.insert(all_providers, {
        id = provider_id,
        name = self:getProviderDisplayName(provider_id),
        is_custom = false,
      })
    end

    -- Custom providers
    local custom_providers = f.custom_providers or {}
    for _idx, cp in ipairs(custom_providers) do
      table.insert(all_providers, {
        id = cp.id,
        name = cp.name or cp.id,
        is_custom = true,
      })
    end

    -- Sort by name
    table.sort(all_providers, function(a, b)
      return a.name:lower() < b.name:lower()
    end)
    return all_providers
  end

  -- Show trusted providers dialog for privacy settings
  function AskGPT:showTrustedProvidersDialog()
    local CheckButton = require("ui/widget/checkbutton")
    local ButtonDialog = require("ui/widget/buttondialog")

    local f = self.settings:readSetting("features") or {}
    local current_trusted = f.trusted_providers or {}

    local all_providers = providers(self, f)
    -- Track selection state
    local selected = {}
    for _idx, provider_id in ipairs(current_trusted) do
      selected[provider_id] = true
    end

    -- Build checkbox buttons
    local buttons = {}
    for _idx, provider in ipairs(all_providers) do
      local display_name = provider.name
      if provider.is_custom then
        display_name = display_name .. " " .. _("(custom)")
      end

      table.insert(buttons, {{
        text = (selected[provider.id] and "☑ " or "☐ ") .. display_name,
        align = "left",
        callback = function()
          selected[provider.id] = not selected[provider.id]
          -- Rebuild dialog to show updated state
          UIManager:close(self._trusted_providers_dialog)
          self:showTrustedProvidersDialog()
        end,
      }})
    end

    -- Add save/cancel buttons
    table.insert(buttons, {
      {
        text = _("Cancel"),
        callback = function()
          UIManager:close(self._trusted_providers_dialog)
        end,
      },
      {
        text = _("Save"),
        callback = function()
          -- Build new trusted list from selection
          local new_trusted = {}
          for provider_id, is_selected in pairs(selected) do
            if is_selected then
              table.insert(new_trusted, provider_id)
            end
          end
          -- Sort for consistency
          table.sort(new_trusted)

          -- Save
          f.trusted_providers = new_trusted
          self.settings:saveSetting("features", f)
          self.settings:flush()
          self:updateConfigFromSettings()

          UIManager:close(self._trusted_providers_dialog)

          -- Show confirmation
          local msg
          if #new_trusted == 0 then
            msg = _("Trusted Providers: None")
          else
            msg = T(_("Trusted Providers: %1"), table.concat(new_trusted, ", "))
          end
          UIManager:show(Notification:new{
            text = msg,
            timeout = 3,
          })
        end,
      },
    })

    self._trusted_providers_dialog = ButtonDialog:new{
      title = _("Select providers to trust\n\nTrusted providers bypass data sharing controls."),
      buttons = buttons,
    }
    UIManager:show(self._trusted_providers_dialog)
  end
end
