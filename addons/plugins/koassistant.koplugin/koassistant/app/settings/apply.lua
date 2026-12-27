local logger = require("logger")

return function(AskGPT, configuration)
  function AskGPT:updateConfigFromSettings()
    -- Update configuration with values from settings
    -- Provider and model are stored inside features table
    local features = self.settings:readSetting("features") or {}

    configuration.provider = features.provider or "anthropic"
    configuration.model = features.model

    -- Merge settings into existing features table instead of replacing it.
    -- This preserves runtime-only keys (context flags, book_metadata, etc.)
    -- that callers set before the network callback fires.
    -- Skip runtime-only keys that may have leaked into saved settings.
    local runtime_only_keys = {
      is_general_context = true,
      is_book_context = true,
      is_multi_book_context = true,
      book_metadata = true,
      book_context = true,
      books_info = true,
      selection_data = true,
      compact_view = true,
      dictionary_view = true,
      minimal_buttons = true,
      is_full_page_translate = true,
    }
    if not configuration.features then
      configuration.features = features
    else
      for k, v in pairs(features) do
        if not runtime_only_keys[k] then
          configuration.features[k] = v
        end
      end
    end

    -- Ensure transient flags are cleared (these are only set at runtime for specific actions)
    -- This prevents flags from "leaking" to other actions
    configuration.features.compact_view = nil
    configuration.features.dictionary_view = nil
    configuration.features.minimal_buttons = nil
    configuration.features.is_full_page_translate = nil  -- Only set by translateCurrentPage

    -- Log the current configuration for debugging
    local config_parts = {
      "provider=" .. (configuration.provider or "nil"),
      "model=" .. (configuration.model or "default"),
    }

    -- Always show AI behavior variant
    table.insert(config_parts, "behavior=" .. (features.selected_behavior or "standard"))

    -- Add other relevant settings if they differ from defaults
    if features.default_temperature and features.default_temperature ~= 0.7 then
      table.insert(config_parts, "temp=" .. features.default_temperature)
    end
    -- Show per-provider reasoning settings
    if features.anthropic_adaptive then
      table.insert(config_parts, "anthropic_adaptive=" .. (features.anthropic_effort or "high"))
    end
    if features.anthropic_reasoning then
      table.insert(config_parts, "anthropic_thinking=" .. (features.reasoning_budget or 32000))
    end
    if features.openai_reasoning then
      table.insert(config_parts, "openai_reasoning=" .. (features.reasoning_effort or "medium"))
    end
    if features.gemini_reasoning then
      table.insert(config_parts, "gemini_thinking=" .. (features.reasoning_depth or "high"))
    end
    -- Always show debug level when debug is enabled
    if features.debug then
      table.insert(config_parts, "debug=" .. (features.debug_display_level or "names"))
    end
    if features.enable_streaming == false then
      table.insert(config_parts, "streaming=off")
    end
    if features.render_markdown == false then
      table.insert(config_parts, "markdown=off")
    end

    logger.info("KOAssistant config: " .. table.concat(config_parts, ", "))
  end
end
