local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local SettingsSchema = require("koassistant_settings_schema")

return function(AskGPT)
  -- Reset custom providers and models only
  function AskGPT:resetCustomProvidersModels(silent)
    local features = self.settings:readSetting("features") or {}

    -- Clear custom providers, models, and default model selections
    features.custom_providers = nil
    features.custom_models = nil
    features.provider_default_models = nil

    self.settings:saveSetting("features", features)
    self.settings:flush()
    self:updateConfigFromSettings()

    if not silent then
      UIManager:show(Notification:new{
        text = _("Custom providers and models reset"),
        timeout = 2,
      })
    end
  end

  -- Reset behaviors and domains (custom behaviors created via UI)
  function AskGPT:resetBehaviorsDomains()
    local features = self.settings:readSetting("features") or {}
    features.custom_behaviors = nil
    self.settings:saveSetting("features", features)
    self.settings:flush()
    self:updateConfigFromSettings()
  end

  -- Reset API keys
  function AskGPT:resetAPIKeys()
    local features = self.settings:readSetting("features") or {}
    features.api_keys = nil
    self.settings:saveSetting("features", features)
    self.settings:flush()
    self:updateConfigFromSettings()
  end

  -- Internal: Reset feature settings using centralized defaults (no notification)
  function AskGPT:_resetFeatureSettingsInternal()
    local features = self.settings:readSetting("features") or {}

    -- Apply defaults, preserving API keys, custom content, user customizations,
    -- language/behavior/domain choices, and migration flags
    local new_features = SettingsSchema.applyDefaults(features, {
      "features.api_keys",
      "features.custom_behaviors",
      "features.custom_models",
      "features.provider_default_models",
      "features.custom_providers",
      "features.gesture_actions",
      -- User choices (not toggleable feature settings)
      "features.selected_behavior",
      "features.selected_domain",
      "features.custom_domains",
      "features.trusted_providers",
      "features.translation_language",
      "features.dictionary_language",
      "features.interaction_languages",
      "features.additional_languages",
      "features.primary_language",
      "features.markdown_font_size",
      "features.export_custom_path",
      -- Migration flags (prevent re-migration)
      "features.languages_migrated",
    })

    self.settings:saveSetting("features", new_features)
    self.settings:flush()
    self:updateConfigFromSettings()
  end

  -- Quick reset: Settings only
  function AskGPT:quickResetSettings()
    self:_resetFeatureSettingsInternal()
    UIManager:show(Notification:new{
      text = _("Settings reset to defaults"),
      timeout = 2,
    })
  end

  -- Quick reset: Actions only (all action-related settings)
  function AskGPT:quickResetActions()
    self:resetCustomActions(true)
    self:resetActionEdits(true)
    self:resetActionMenus(true)
    self:resetQaUtilities()
    self:resetQsItems()
    UIManager:show(Notification:new{
      text = _("All action settings reset"),
      timeout = 2,
    })
  end

  -- Quick reset: Fresh start (everything except API keys and chats)
  function AskGPT:quickResetFreshStart()
    self:_resetFeatureSettingsInternal()
    self:resetCustomActions(true)
    self:resetActionEdits(true)
    self:resetActionMenus(true)
    self:resetCustomProvidersModels(true)
    self:resetBehaviorsDomains()
    -- QA/QS ordering keys (visibility flags already reset by _resetFeatureSettingsInternal)
    self.settings:delSetting("qa_utilities_order")
    self.settings:delSetting("qs_items_order")

    -- Fresh start: also clear user choices preserved by _resetFeatureSettingsInternal
    -- (keeps API keys, languages, and migration flags)
    local features = self.settings:readSetting("features") or {}
    features.selected_behavior = nil
    features.selected_domain = nil
    features.custom_domains = nil
    features.trusted_providers = nil
    features.gesture_actions = nil
    features.markdown_font_size = nil
    features.export_custom_path = nil
    self.settings:saveSetting("features", features)
    self.settings:flush()
    self:updateConfigFromSettings()

    UIManager:show(Notification:new{
      text = _("Fresh start complete - API keys preserved"),
      timeout = 2,
    })
  end
end
