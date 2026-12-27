return function(SystemPrompts, Languages)
    -- Parse user languages into primary and full list
    -- Supports both new array format (interaction_languages) and old string format (user_languages)
    -- @param user_languages: Comma-separated string of languages (old format) OR array of languages (new format)
    -- @param primary_override: Optional explicit primary language override
    -- @return primary: Primary language ID (override if valid, else first in list)
    -- @return primary_display: Primary language in native script
    -- @return languages_list: Full comma-separated string of all languages in native script
    function SystemPrompts.parseUserLanguages(user_languages, primary_override)
        local languages = {}

        -- Handle array format (new)
        if type(user_languages) == "table" then
            for _, lang in ipairs(user_languages) do
                if lang and lang ~= "" then
                    table.insert(languages, lang)
                end
            end
        -- Handle string format (old)
        elseif type(user_languages) == "string" and user_languages ~= "" then
            local trimmed = user_languages:match("^%s*(.-)%s*$")
            if trimmed ~= "" then
                for lang in trimmed:gmatch("([^,]+)") do
                    local lang_trimmed = lang:match("^%s*(.-)%s*$")
                    if lang_trimmed ~= "" then
                        table.insert(languages, lang_trimmed)
                    end
                end
            end
        end

        -- Auto-detect from KOReader UI language when no languages configured
        if #languages == 0 then
            local detected = Languages.detectFromKOReader()
            if detected then
                local display = Languages.getDisplay(detected)
                return detected, display, display
            end
            return "English", "English", "English"  -- ultimate fallback
        end

        -- Determine primary: override if valid, else first
        local primary = languages[1]
        if primary_override and primary_override ~= "" then
            for _, lang in ipairs(languages) do
                if lang == primary_override then
                    primary = primary_override
                    break
                end
            end
        end

        -- Convert to native script display
        local display_languages = {}
        for _, lang in ipairs(languages) do
            table.insert(display_languages, Languages.getDisplay(lang))
        end

        return primary, Languages.getDisplay(primary), table.concat(display_languages, ", ")
    end

    -- Build language instruction for system prompt
    -- @param user_languages: Comma-separated string or array of languages
    -- @param primary_override: Optional explicit primary language override
    -- @return string: Language instruction text (uses English names in prompts)
    function SystemPrompts.buildLanguageInstruction(user_languages, primary_override, response_language)
        if response_language and response_language ~= "" then
            return string.format("Respond in %s. Preserve the original language of quoted passages, names and code where appropriate.", response_language)
        end
        local primary = SystemPrompts.parseUserLanguages(user_languages, primary_override)
        return string.format(
            "Response language: Follow an explicit request for a response language. Otherwise, " ..
            "answer in the language of the user's latest question or comment (including [User Question] " ..
            "and [Additional user input]). If the user only supplied text to explain or selected an excerpt, " ..
            "use the language of that text. Built-in action instructions, examples and metadata do not determine " ..
            "the response language. If there is no clear language in the user's input, use %s.",
            primary
        )
    end

    -- Get effective translation language
    -- @param config: {
    --   translation_use_primary: boolean,
    --   interaction_languages: array (new format) OR user_languages: string (old format),
    --   primary_language: string (optional explicit override),
    --   translation_language: string (fallback when not using primary)
    -- }
    -- @return string: Effective translation target language
    function SystemPrompts.getEffectiveTranslationLanguage(config)
        config = config or {}

        -- Use interaction_languages (new) or user_languages (old) for primary lookup
        local langs = config.interaction_languages or config.user_languages
        local primary, _ = SystemPrompts.parseUserLanguages(langs, config.primary_language)

        -- Use primary if: toggle is on, OR translation_language is the __PRIMARY__ sentinel
        local lang = config.translation_language
        if config.translation_use_primary ~= false or
           lang == "__PRIMARY__" or lang == nil or lang == "" then
            return primary
        end

        return lang
    end

    -- Get effective dictionary language (for Dictionary action responses)
    -- @param config: {
    --   dictionary_language: string (optional, default follows the lookup input),
    --   translation_use_primary: boolean,
    --   interaction_languages: array (new format) OR user_languages: string (old format),
    --   primary_language: string (optional explicit override),
    --   translation_language: string (fallback when not using primary)
    -- }
    -- @return string or nil: Explicit dictionary response language, or nil to follow input
    function SystemPrompts.getEffectiveDictionaryLanguage(config)
        config = config or {}

        local dict_lang = config.dictionary_language

        if dict_lang == nil or dict_lang == "" then
            return nil
        end

        if dict_lang == "__FOLLOW_TRANSLATION__" then
            return SystemPrompts.getEffectiveTranslationLanguage(config)
        end

        -- If __FOLLOW_PRIMARY__, use primary language directly
        if dict_lang == "__FOLLOW_PRIMARY__" then
            -- Use interaction_languages (new) or user_languages (old)
            local langs = config.interaction_languages or config.user_languages
            local primary, _ = SystemPrompts.parseUserLanguages(langs, config.primary_language)
            return primary
        end

        return dict_lang
    end

    -- Get effective dictionary source language (for specifying input word language)
    -- @param config: {
    --   dictionary_source_language: string (optional, default "auto")
    -- }
    -- @return string or nil: Source language or nil for auto-detect
    function SystemPrompts.getEffectiveDictionarySourceLanguage(config)
        config = config or {}

        local source_lang = config.dictionary_source_language

        -- "auto" or not set means auto-detect (return nil)
        if source_lang == "auto" or source_lang == nil or source_lang == "" then
            return nil
        end

        return source_lang
    end
end
