local logger = require("logger")

return function(config, temp_config, highlightedText, additional_input)
    -- Resolve effective translation language (uses SystemPrompts for consistency)
    local SystemPrompts = require("prompts.system_prompts")
    local effective_translation_language = SystemPrompts.getEffectiveTranslationLanguage({
        translation_use_primary = config.features.translation_use_primary,
        interaction_languages = config.features.interaction_languages,
        user_languages = config.features.user_languages,
        primary_language = config.features.primary_language,
        translation_language = config.features.translation_language,
    })

    -- Resolve effective dictionary language (for dictionary action)
    local effective_dictionary_language = SystemPrompts.getEffectiveDictionaryLanguage({
        dictionary_language = config.features.dictionary_language,
        translation_use_primary = config.features.translation_use_primary,
        interaction_languages = config.features.interaction_languages,
        user_languages = config.features.user_languages,
        primary_language = config.features.primary_language,
        translation_language = config.features.translation_language,
    })
    -- Store resolved languages back to temp_config for viewer's RTL detection
    -- (temp_config.features is a separate copy from config.features)
    temp_config.features.dictionary_language = effective_dictionary_language
    temp_config.features.translation_language = effective_translation_language

    local dictionary_prompt_language = effective_dictionary_language
    if not dictionary_prompt_language then
        local primary = SystemPrompts.parseUserLanguages(
            config.features.interaction_languages or config.features.user_languages,
            config.features.primary_language
        )
        dictionary_prompt_language = "the language explicitly requested by the user or, by default, " ..
            "their additional question; without a question, use the language of the selected word " ..
            "and its context (if unclear, use " .. primary .. ")"
    end

    -- Build data for consolidated message
    logger.info("KOAssistant: buildConsolidatedMessage - highlightedText:", highlightedText and #highlightedText or "nil/empty")
    logger.info("KOAssistant: config.features.book_metadata=", config.features and config.features.book_metadata and "present" or "nil")
    if config.features and config.features.book_metadata then
        logger.info("KOAssistant: book_metadata.title=", config.features.book_metadata.title or "nil")
    end
    -- Consume X-Ray context prefix (transient flag set by action buttons from chatAboutItem)
    local xray_prefix = config.features and config.features._xray_context_prefix
    if config.features then config.features._xray_context_prefix = nil end

    local message_data = {
        highlighted_text = highlightedText,
        additional_input = additional_input,
        book_metadata = config.features.book_metadata,
        books_info = config.features.books_info,
        book_context = config.features.book_context,
        translation_language = effective_translation_language,
        dictionary_language = dictionary_prompt_language,
        -- Context from dictionary hook (surrounding text)
        context = not config.features._no_context_available and config.features.dictionary_context or "",
        dictionary_context_mode = config.features.dictionary_context_mode,
        selection_source = not (config.features._no_context_available or xray_prefix)
            and (config.features.is_full_page_translate and "page" or "selection") or nil,
        -- X-Ray context prefix (injected before action prompt in message builder)
        request_prefix = xray_prefix,
    }
    logger.info("KOAssistant: message_data.book_metadata=", message_data.book_metadata and "present" or "nil")
    return message_data, xray_prefix
end
