local Languages = require("koassistant_languages")

return function(AskGPT)
  -- Get the effective primary language (with override support)
  -- Supports both new array format (interaction_languages) and old string format (user_languages)
  function AskGPT:getEffectivePrimaryLanguage()
    local features = self.settings:readSetting("features") or {}
    local override = features.primary_language

    -- Try new array format first
    local languages = features.interaction_languages
    if not languages or #languages == 0 then
      -- Fall back to old string format for backward compatibility
      local user_languages = features.user_languages or ""
      if user_languages == "" then
        -- Auto-detect from KOReader UI language
        return Languages.detectFromKOReader()
      end
      languages = {}
      for lang in user_languages:gmatch("([^,]+)") do
        local trimmed = lang:match("^%s*(.-)%s*$")
        if trimmed ~= "" then
          table.insert(languages, trimmed)
        end
      end
    end

    if #languages == 0 then
      -- Auto-detect from KOReader UI language
      return Languages.detectFromKOReader()
    end

    -- Check if override is valid (exists in list)
    if override and override ~= "" then
      for _i, lang in ipairs(languages) do
        if lang == override then
          return override
        end
      end
    end

    -- Default to first language
    return languages[1]
  end

  -- Get the language label for the interface
  -- Wrapper for schema access
  function AskGPT:getLanguageDisplay(lang_id)
    return Languages.getDisplay(lang_id)
  end

  -- Get combined languages list (interaction + additional, deduplicated)
  -- Used for translation/dictionary language pickers
  function AskGPT:getCombinedLanguages()
    local features = self.settings:readSetting("features") or {}
    local combined = {}
    local seen = {}

    -- Add interaction languages first
    for _i, lang in ipairs(features.interaction_languages or {}) do
      if not seen[lang] then
        table.insert(combined, lang)
        seen[lang] = true
      end
    end

    -- Add additional languages
    for _i, lang in ipairs(features.additional_languages or {}) do
      if not seen[lang] then
        table.insert(combined, lang)
        seen[lang] = true
      end
    end

    -- Fall back to old string format if arrays are empty
    if #combined == 0 then
      local user_languages = features.user_languages or ""
      for lang in user_languages:gmatch("([^,]+)") do
        local trimmed = lang:match("^%s*(.-)%s*$")
        if trimmed ~= "" and not seen[trimmed] then
          table.insert(combined, trimmed)
          seen[trimmed] = true
        end
      end
    end

    return combined
  end
end
