local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template
local logger = require("logger")

return function(AskGPT)
  -- Internal: Perform custom reset based on selected options
  function AskGPT:_performCustomReset(state)
    local reset_items = {}

    if state.reset_settings then
      self:_resetFeatureSettingsInternal()
      table.insert(reset_items, _("settings"))
    end
    if state.reset_custom_actions then
      self:resetCustomActions(true)
      table.insert(reset_items, _("custom actions"))
    end
    if state.reset_action_edits then
      self:resetActionEdits(true)
      table.insert(reset_items, _("action edits"))
    end
    if state.reset_action_menus then
      self:resetActionMenus(true)
      table.insert(reset_items, _("action menus"))
    end
    if state.reset_providers_models then
      self:resetCustomProvidersModels(true)
      table.insert(reset_items, _("providers/models"))
    end
    if state.reset_behaviors_domains then
      self:resetBehaviorsDomains()
      table.insert(reset_items, _("behaviors/domains"))
    end
    if state.reset_api_keys then
      self:resetAPIKeys()
      table.insert(reset_items, _("API keys"))
    end

    if #reset_items > 0 then
      UIManager:show(Notification:new{
        text = T(_("Reset: %1"), table.concat(reset_items, ", ")),
        timeout = 3,
      })
    else
      UIManager:show(Notification:new{
        text = _("Nothing selected to reset"),
        timeout = 2,
      })
    end
  end

  -- Validate and sanitize action overrides during restore
  function AskGPT:_validateActionOverrides(overrides)
    if not overrides or type(overrides) ~= "table" then
      return {}, {}
    end

    local valid_overrides = {}
    local warnings = {}
    local Actions = require("prompts.actions")

    for action_id, override_config in pairs(overrides) do
      -- Check if the base action still exists
      local base_action = Actions[action_id]
      if base_action then
        -- Action exists, keep the override
        valid_overrides[action_id] = override_config
      else
        -- Action no longer exists, skip and warn
        table.insert(warnings, string.format("Skipped override for missing action: %s", action_id))
        logger.warn("BackupRestore: Skipped override for missing action:", action_id)
      end
    end

    return valid_overrides, warnings
  end
end
