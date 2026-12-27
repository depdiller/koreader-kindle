local ActionData = {}

function ActionData.duplicate(duplicate)
    -- Build action data for saving
    local action_data = {
        text = duplicate.text,
        context = duplicate.context,
        prompt = duplicate.prompt or "",
        behavior_variant = duplicate.behavior_variant,
        behavior_override = duplicate.behavior_override,
        include_book_context = duplicate.include_book_context,
        skip_language_instruction = duplicate.skip_language_instruction,
        skip_domain = duplicate.skip_domain,
        enable_web_search = duplicate.enable_web_search,
        reasoning_config = duplicate.reasoning_config,
        extended_thinking = duplicate.extended_thinking,
        thinking_budget = duplicate.thinking_budget,
        provider = duplicate.provider,
        model = duplicate.model,
        -- Context extraction flags (for reading-only actions)
        use_book_text = duplicate.use_book_text,
        use_highlights = duplicate.use_highlights,
        use_annotations = duplicate.use_annotations,
        use_reading_progress = duplicate.use_reading_progress,
        use_reading_stats = duplicate.use_reading_stats,
        use_notebook = duplicate.use_notebook,
        -- NOT copying artifact flags (tightly coupled system)
        -- Requirements & blocking
        requires = duplicate.requires,
        blocked_hint = duplicate.blocked_hint,
        -- View mode flags
        translate_view = duplicate.translate_view,
        compact_view = duplicate.compact_view,
        dictionary_view = duplicate.dictionary_view,
        minimal_buttons = duplicate.minimal_buttons,
        -- Description
        description = duplicate.description,
    }

    -- Add api_params if set
    if duplicate.temperature or duplicate.max_tokens then
        action_data.api_params = {}
        if duplicate.temperature then
            action_data.api_params.temperature = duplicate.temperature
        end
        if duplicate.max_tokens then
            action_data.api_params.max_tokens = duplicate.max_tokens
        end
    end
    return action_data
end

function ActionData.fromState(state)
    -- Convert empty strings to nil
    local behavior_override = (state.behavior_override and state.behavior_override ~= "") and state.behavior_override or nil

    -- Build api_params if temperature is set
    local api_params = nil
    if state.temperature then
        api_params = { temperature = state.temperature }
    end

    return {
        text = state.name,
        behavior_variant = state.behavior_variant,
        behavior_override = behavior_override,
        prompt = state.prompt,
        context = state.context,
        include_book_context = state.include_book_context or nil,
        skip_language_instruction = state.skip_language_instruction or nil,
        skip_domain = state.skip_domain or nil,
        domain = state.domain,
        api_params = api_params,
        reasoning_config = state.reasoning_config,  -- nil = global, "off" = force off, table = per-provider
        -- Legacy fields (backward compatibility)
        extended_thinking = state.extended_thinking,
        thinking_budget = state.thinking_budget,
        provider = state.provider,  -- nil = use global
        model = state.model,        -- nil = use global
        -- Context extraction flags (off by default)
        use_book_text = state.use_book_text or nil,
        use_highlights = state.use_highlights or nil,
        use_annotations = state.use_annotations or nil,
        use_reading_progress = state.use_reading_progress or nil,
        use_reading_stats = state.use_reading_stats or nil,
        use_notebook = state.use_notebook or nil,
        -- View mode flags
        translate_view = state.translate_view or nil,
        compact_view = state.compact_view or nil,
        dictionary_view = state.dictionary_view or nil,
        minimal_buttons = state.minimal_buttons or nil,
        -- Web search (tri-state: nil/true/false - nil means follow global)
        enable_web_search = state.enable_web_search,
        enabled = true,
    }
end

return ActionData
