local Drafts = {}

function Drafts.wizard(existing_prompt)
    return {
        name = existing_prompt and existing_prompt.text or "",
        behavior_variant = existing_prompt and existing_prompt.behavior_variant or nil,  -- nil = use global
        behavior_override = existing_prompt and existing_prompt.behavior_override or "",
        prompt = existing_prompt and existing_prompt.prompt or "",
        context = existing_prompt and existing_prompt.context or nil,
        include_book_context = existing_prompt and existing_prompt.include_book_context or (not existing_prompt and true) or false,
        skip_language_instruction = existing_prompt and existing_prompt.skip_language_instruction or false,
        skip_domain = existing_prompt and existing_prompt.skip_domain or false,
        domain = existing_prompt and existing_prompt.domain or nil,
        temperature = existing_prompt and existing_prompt.temperature or nil,  -- nil = use global
        -- New format: reasoning_config (nil = global, "off" = force off, table = per-provider)
        reasoning_config = existing_prompt and existing_prompt.reasoning_config or nil,
        -- Legacy format (for backward compatibility)
        extended_thinking = existing_prompt and existing_prompt.extended_thinking or nil,
        thinking_budget = existing_prompt and existing_prompt.thinking_budget or nil,
        provider = existing_prompt and existing_prompt.provider or nil,  -- nil = use global
        model = existing_prompt and existing_prompt.model or nil,  -- nil = use global
        -- Context extraction flags (off by default for custom actions)
        use_book_text = existing_prompt and existing_prompt.use_book_text or false,
        use_highlights = existing_prompt and existing_prompt.use_highlights or false,
        use_annotations = existing_prompt and existing_prompt.use_annotations or false,
        use_reading_progress = existing_prompt and existing_prompt.use_reading_progress or false,
        use_reading_stats = existing_prompt and existing_prompt.use_reading_stats or false,
        use_notebook = existing_prompt and existing_prompt.use_notebook or false,
        -- View mode flags
        translate_view = existing_prompt and existing_prompt.translate_view or false,
        compact_view = existing_prompt and existing_prompt.compact_view or false,
        dictionary_view = existing_prompt and existing_prompt.dictionary_view or false,
        minimal_buttons = existing_prompt and existing_prompt.minimal_buttons or false,
        -- Web search (tri-state: nil/true/false)
        enable_web_search = existing_prompt and existing_prompt.enable_web_search,
        existing_prompt = existing_prompt,
    }
end

function Drafts.quick(prompt)
    return {
        prompt_ref = prompt,  -- Reference to the original prompt
        name = prompt.text or "",
        behavior_variant = prompt.behavior_variant,
        behavior_override = prompt.behavior_override or "",
        prompt = prompt.prompt or "",
        context = prompt.context,
        include_book_context = prompt.include_book_context or false,
        skip_language_instruction = prompt.skip_language_instruction or false,
        skip_domain = prompt.skip_domain or false,
        domain = prompt.domain,
        temperature = prompt.temperature,
        reasoning_config = prompt.reasoning_config,
        extended_thinking = prompt.extended_thinking,
        thinking_budget = prompt.thinking_budget,
        provider = prompt.provider,
        model = prompt.model,
        use_book_text = prompt.use_book_text or false,
        use_highlights = prompt.use_highlights or false,
        use_annotations = prompt.use_annotations or false,
        use_reading_progress = prompt.use_reading_progress or false,
        use_reading_stats = prompt.use_reading_stats or false,
        use_notebook = prompt.use_notebook or false,
        -- View mode flags
        translate_view = prompt.translate_view or false,
        compact_view = prompt.compact_view or false,
        dictionary_view = prompt.dictionary_view or false,
        minimal_buttons = prompt.minimal_buttons or false,
        -- Web search (tri-state: nil/true/false)
        enable_web_search = prompt.enable_web_search,
        existing_prompt = prompt,  -- For updatePrompt compatibility
    }
end

return Drafts
