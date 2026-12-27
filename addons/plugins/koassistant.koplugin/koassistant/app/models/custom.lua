local _ = require("koassistant_gettext")

return function(AskGPT)
  -- Helper: Get current provider name
  function AskGPT:getCurrentProvider()
    local features = self.settings:readSetting("features") or {}
    return features.provider or self.configuration.provider or "anthropic"
  end

  -- Helper: Get current model name
  function AskGPT:getCurrentModel()
    local features = self.settings:readSetting("features") or {}
    return features.model or self.configuration.model or "claude-sonnet-4-20250514"
  end

  -- Helper: Get custom models for a provider
  function AskGPT:getCustomModels(provider)
    local features = self.settings:readSetting("features") or {}
    local custom_models = features.custom_models or {}
    return custom_models[provider] or {}
  end

  -- Helper: Save a custom model for a provider
  function AskGPT:saveCustomModel(provider, model)
    local features = self.settings:readSetting("features") or {}
    features.custom_models = features.custom_models or {}
    features.custom_models[provider] = features.custom_models[provider] or {}

    -- Check for duplicates
    for _idx, existing in ipairs(features.custom_models[provider]) do
      if existing == model then
        return false, _("Model already exists")
      end
    end

    -- Check if this is the first model for this provider (especially for custom providers)
    local is_first_model = #features.custom_models[provider] == 0

    table.insert(features.custom_models[provider], model)

    -- If this is the first custom model for a custom provider with no default model,
    -- automatically set it as the user's default
    if is_first_model and self:isCustomProvider(provider) then
      local cp = self:getCustomProvider(provider)
      if cp and (not cp.default_model or cp.default_model == "") then
        features.provider_default_models = features.provider_default_models or {}
        features.provider_default_models[provider] = model
      end
    end

    self.settings:saveSetting("features", features)
    self.settings:flush()
    return true
  end

  -- Helper: Remove a custom model for a provider
  function AskGPT:removeCustomModel(provider, model)
    local features = self.settings:readSetting("features") or {}
    if not features.custom_models or not features.custom_models[provider] then
      return false
    end

    for i, existing in ipairs(features.custom_models[provider]) do
      if existing == model then
        table.remove(features.custom_models[provider], i)
        self.settings:saveSetting("features", features)
        self.settings:flush()

        -- If removed model was selected, reset to effective default
        if self:getCurrentModel() == model then
          features.model = self:getEffectiveDefaultModel(provider)
          self.settings:saveSetting("features", features)
          self.settings:flush()
          self:updateConfigFromSettings()
        end
        return true
      end
    end
    return false
  end

  -- Helper: Check if a model is a custom model for the current provider
  function AskGPT:isCustomModel(provider, model)
    local custom_models = self:getCustomModels(provider)
    for _idx, custom in ipairs(custom_models) do
      if custom == model then
        return true
      end
    end
    return false
  end
end
