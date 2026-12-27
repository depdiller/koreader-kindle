return function(AskGPT)
  -- Helper: Get user's preferred default model for a provider
  function AskGPT:getUserDefaultModel(provider)
    local features = self.settings:readSetting("features") or {}
    local provider_defaults = features.provider_default_models or {}
    return provider_defaults[provider]
  end

  -- Helper: Set user's preferred default model for a provider
  function AskGPT:setUserDefaultModel(provider, model)
    local features = self.settings:readSetting("features") or {}
    features.provider_default_models = features.provider_default_models or {}
    features.provider_default_models[provider] = model
    self.settings:saveSetting("features", features)
    self.settings:flush()
  end

  -- Helper: Clear user's preferred default model for a provider
  function AskGPT:clearUserDefaultModel(provider)
    local features = self.settings:readSetting("features") or {}
    if features.provider_default_models then
      features.provider_default_models[provider] = nil
      self.settings:saveSetting("features", features)
      self.settings:flush()
    end
  end

  -- Helper: Get effective default model (user default or system default)
  function AskGPT:getEffectiveDefaultModel(provider)
    -- First check user's preferred default
    local user_default = self:getUserDefaultModel(provider)
    if user_default then
      return user_default
    end

    -- Check if this is a custom provider
    local custom_provider = self:getCustomProvider(provider)
    if custom_provider then
      return custom_provider.default_model or ""
    end

    -- Fall back to system default for built-in providers
    local Defaults = require("koassistant_api.defaults")
    local provider_defaults = Defaults.ProviderDefaults[provider]
    if provider_defaults and provider_defaults.model then
      return provider_defaults.model
    end

    return nil
  end
end
