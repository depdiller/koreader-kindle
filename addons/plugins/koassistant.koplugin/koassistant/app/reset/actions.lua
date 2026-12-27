local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local SettingsSchema = require("koassistant_settings_schema")

return function(AskGPT)
  -- Reset feature settings to defaults (preserves API keys, custom actions/behaviors, custom models)
  function AskGPT:resetFeatureSettings()
    self:_resetFeatureSettingsInternal()
    UIManager:show(Notification:new{
      text = _("Feature settings reset to defaults"),
      timeout = 2,
    })
  end

  -- Reset all customizations (preserves API keys and chat history only)
  -- Note: This function is kept for backup restore compatibility, but is no longer in the menu
  function AskGPT:resetAllCustomizations()
    local features = self.settings:readSetting("features") or {}

    -- Apply defaults, preserving only API keys
    local new_features = SettingsSchema.applyDefaults(features, {
      "features.api_keys",
    })

    self.settings:saveSetting("features", new_features)

    -- Clear all other top-level settings (custom actions, overrides, all menu configs)
    self:resetCustomActions(true)
    self:resetActionEdits(true)
    self:resetActionMenus(true)
    self:resetQaUtilities()
    self:resetQsItems()
    -- Legacy cleanup
    self.settings:delSetting("disabled_prompts")

    self.settings:flush()
    self:updateConfigFromSettings()

    UIManager:show(Notification:new{
      text = _("All customizations reset"),
      timeout = 2,
    })
  end

  -- Clear all chat history
  function AskGPT:clearAllChatHistory()
    local ChatHistoryManager = require("koassistant_chat_history_manager")
    local ChatHistoryDialog = require("koassistant_chat_history_dialog")
    local chat_manager = ChatHistoryManager:new()
    local deleted, locations, failures = chat_manager:deleteAllChats()
    ChatHistoryDialog.showBulkDeleteResult(deleted, failures > 0)
  end

  -- Reset custom actions only (user-created actions)
  function AskGPT:resetCustomActions(silent)
    self.action_service:resetUserActions()

    if not silent then
      UIManager:show(Notification:new{
        text = _("Custom actions deleted"),
        timeout = 2,
      })
    end
  end

  -- Reset action edits only (overrides to built-in actions + disabled actions)
  function AskGPT:resetActionEdits(silent)
    self.settings:delSetting("builtin_action_overrides")
    self.settings:delSetting("disabled_actions")
    self.settings:flush()

    if not silent then
      UIManager:show(Notification:new{
        text = _("Action edits reset to defaults"),
        timeout = 2,
      })
    end
  end

  -- Reset action menus only (highlight/dictionary/quick actions menu configs)
  function AskGPT:resetActionMenus(silent)
    -- Highlight menu actions
    self.settings:delSetting("highlight_menu_actions")
    self.settings:delSetting("_dismissed_highlight_actions")
    self.settings:delSetting("_dismissed_highlight_menu_actions")
    -- Dictionary popup actions
    self.settings:delSetting("dictionary_popup_actions")
    self.settings:delSetting("_dictionary_popup_actions")
    self.settings:delSetting("_dismissed_dictionary_actions")
    self.settings:delSetting("_dismissed_dictionary_popup_actions")
    -- Quick actions
    self.settings:delSetting("quick_actions_list")
    self.settings:delSetting("_dismissed_quick_actions")
    -- General menu actions
    self.settings:delSetting("general_menu_actions")
    self.settings:delSetting("_dismissed_general_menu_actions")
    -- File browser actions
    self.settings:delSetting("file_browser_actions")
    self.settings:delSetting("_dismissed_file_browser_actions")
    -- Input dialog actions (all 4 contexts)
    self.settings:delSetting("input_book_actions")
    self.settings:delSetting("_dismissed_input_book_actions")
    self.settings:delSetting("input_book_fb_actions")
    self.settings:delSetting("_dismissed_input_book_fb_actions")
    self.settings:delSetting("input_highlight_actions")
    self.settings:delSetting("_dismissed_input_highlight_actions")
    self.settings:delSetting("input_xray_chat_actions")
    self.settings:delSetting("_dismissed_input_xray_chat_actions")
    self.settings:flush()

    if not silent then
      UIManager:show(InfoMessage:new{
        text = _("Action menus reset to defaults.") .. "\n" .. _("Restart KOReader for highlight menu changes to apply."),
      })
    end
  end
end
