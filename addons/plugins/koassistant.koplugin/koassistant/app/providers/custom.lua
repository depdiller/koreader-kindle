local _ = require("koassistant_gettext")

return function(AskGPT)
  -------------------------------------------------------------------------------
  -- CUSTOM PROVIDER HELPERS
  -------------------------------------------------------------------------------

  -- Helper: Get all custom providers
  function AskGPT:getCustomProviders()
    local features = self.settings:readSetting("features") or {}
    return features.custom_providers or {}
  end

  -- Helper: Get a custom provider by ID
  function AskGPT:getCustomProvider(provider_id)
    local custom_providers = self:getCustomProviders()
    for _idx, cp in ipairs(custom_providers) do
      if cp.id == provider_id then
        return cp
      end
    end
    return nil
  end

  -- Helper: Check if a provider ID is a custom provider
  function AskGPT:isCustomProvider(provider_id)
    return self:getCustomProvider(provider_id) ~= nil
  end

  -- Helper: Get display name for a provider (custom or built-in)
  function AskGPT:getProviderDisplayName(provider_id)
    -- Check if it's a custom provider
    local custom = self:getCustomProvider(provider_id)
    if custom then
      return custom.name
    end
    -- Built-in provider: capitalize first letter
    return provider_id:gsub("^%l", string.upper)
  end

  -- Helper: Generate a unique ID for a custom provider
  function AskGPT:generateCustomProviderId(name)
    -- Convert name to lowercase, replace spaces with underscores
    local base_id = "custom_" .. name:lower():gsub("%s+", "_"):gsub("[^a-z0-9_]", "")

    -- Check for uniqueness
    local custom_providers = self:getCustomProviders()
    local id = base_id
    local counter = 1
    while true do
      local exists = false
      for _idx, cp in ipairs(custom_providers) do
        if cp.id == id then
          exists = true
          break
        end
      end
      if not exists then
        break
      end
      counter = counter + 1
      id = base_id .. "_" .. counter
    end

    return id
  end

  -- Helper: Save a new custom provider
  -- @param config table: {name, base_url, default_model, api_key_required}
  -- @return boolean, string|nil: success, error message
  function AskGPT:saveCustomProvider(config)
    if not config.name or config.name == "" then
      return false, _("Provider name is required")
    end
    if not config.base_url or config.base_url == "" then
      return false, _("Base URL is required")
    end

    local features = self.settings:readSetting("features") or {}
    features.custom_providers = features.custom_providers or {}

    -- Check for duplicate names
    for _idx, existing in ipairs(features.custom_providers) do
      if existing.name:lower() == config.name:lower() then
        return false, _("A provider with this name already exists")
      end
    end

    -- Generate unique ID
    local id = self:generateCustomProviderId(config.name)

    local new_provider = {
      id = id,
      name = config.name,
      base_url = config.base_url,
      default_model = config.default_model or "",
      api_key_required = config.api_key_required ~= false,  -- default true
    }

    table.insert(features.custom_providers, new_provider)
    self.settings:saveSetting("features", features)
    self.settings:flush()
    return true, id
  end

  -- Helper: Update an existing custom provider
  function AskGPT:updateCustomProvider(provider_id, updates)
    local features = self.settings:readSetting("features") or {}
    if not features.custom_providers then
      return false
    end

    for i, cp in ipairs(features.custom_providers) do
      if cp.id == provider_id then
        -- Apply updates
        if updates.name then cp.name = updates.name end
        if updates.base_url then cp.base_url = updates.base_url end
        if updates.default_model ~= nil then cp.default_model = updates.default_model end
        if updates.api_key_required ~= nil then cp.api_key_required = updates.api_key_required end

        features.custom_providers[i] = cp
        self.settings:saveSetting("features", features)
        self.settings:flush()
        return true
      end
    end
    return false
  end

  -- Helper: Remove a custom provider
  function AskGPT:removeCustomProvider(provider_id)
    local features = self.settings:readSetting("features") or {}
    if not features.custom_providers then
      return false
    end

    for i, cp in ipairs(features.custom_providers) do
      if cp.id == provider_id then
        table.remove(features.custom_providers, i)

        -- If removed provider was selected, reset to default (anthropic)
        if features.provider == provider_id then
          features.provider = "anthropic"
          features.model = nil  -- Reset model too
        end

        -- Also remove any custom models for this provider
        if features.custom_models and features.custom_models[provider_id] then
          features.custom_models[provider_id] = nil
        end

        -- Remove API key for this provider
        if features.api_keys and features.api_keys[provider_id] then
          features.api_keys[provider_id] = nil
        end

        self.settings:saveSetting("features", features)
        self.settings:flush()
        self:updateConfigFromSettings()
        return true
      end
    end
    return false
  end
end
