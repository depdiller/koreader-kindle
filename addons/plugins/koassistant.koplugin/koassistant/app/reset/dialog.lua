local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")

return function(AskGPT)
  -- Show custom reset dialog with checklist
  function AskGPT:showCustomResetDialog()
    self:_showCustomResetOptionsDialog({
      reset_settings = false,
      reset_custom_actions = false,
      reset_action_edits = false,
      reset_action_menus = false,
      reset_providers_models = false,
      reset_behaviors_domains = false,
      reset_api_keys = false,
    })
  end

  -- Internal: Show custom reset options dialog
  function AskGPT:_showCustomResetOptionsDialog(state)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog

    local function toggleText(label, is_reset, warning)
      if is_reset then
        return label .. ": " .. _("✓ Reset") .. (warning or "")
      else
        return label .. ": " .. _("✗ Keep")
      end
    end

    local buttons = {
      {{
        text = toggleText(_("Settings"), state.reset_settings),
        callback = function()
          UIManager:close(dialog)
          state.reset_settings = not state.reset_settings
          self:_showCustomResetOptionsDialog(state)
        end,
      }},
      {{
        text = toggleText(_("Custom actions"), state.reset_custom_actions),
        callback = function()
          UIManager:close(dialog)
          state.reset_custom_actions = not state.reset_custom_actions
          self:_showCustomResetOptionsDialog(state)
        end,
      }},
      {{
        text = toggleText(_("Action edits"), state.reset_action_edits),
        callback = function()
          UIManager:close(dialog)
          state.reset_action_edits = not state.reset_action_edits
          self:_showCustomResetOptionsDialog(state)
        end,
      }},
      {{
        text = toggleText(_("Action menus"), state.reset_action_menus),
        callback = function()
          UIManager:close(dialog)
          state.reset_action_menus = not state.reset_action_menus
          self:_showCustomResetOptionsDialog(state)
        end,
      }},
      {{
        text = toggleText(_("Custom providers & models"), state.reset_providers_models),
        callback = function()
          UIManager:close(dialog)
          state.reset_providers_models = not state.reset_providers_models
          self:_showCustomResetOptionsDialog(state)
        end,
      }},
      {{
        text = toggleText(_("Behaviors & domains"), state.reset_behaviors_domains),
        callback = function()
          UIManager:close(dialog)
          state.reset_behaviors_domains = not state.reset_behaviors_domains
          self:_showCustomResetOptionsDialog(state)
        end,
      }},
      {{
        text = toggleText(_("API keys"), state.reset_api_keys, " ⚠"),
        callback = function()
          UIManager:close(dialog)
          state.reset_api_keys = not state.reset_api_keys
          self:_showCustomResetOptionsDialog(state)
        end,
      }},
      {{
        text = _("Reset Selected"),
        callback = function()
          UIManager:close(dialog)
          self:_performCustomReset(state)
        end,
      }},
    }

    dialog = ButtonDialog:new{
      title = _("What would you like to reset?"),
      buttons = buttons,
    }
    UIManager:show(dialog)
  end
end
