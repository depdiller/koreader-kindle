local Overrides = require("koassistant.editors.prompts.overrides")

local Catalog = {}

local function entryFor(prompt, group, overrides, resolveTemplate)
    local context = prompt.original_context == "both" and "both" or group

    -- Extract temperature from api_params if present
    local temperature = prompt.api_params and prompt.api_params.temperature or nil

    -- Resolve template to prompt text if needed (for built-in actions)
    local prompt_text = prompt.prompt
    if not prompt_text and prompt.template then
        prompt_text = resolveTemplate(prompt.template, prompt_text)
    end

    -- Build the entry
    local entry = {
        text = prompt.text,
        behavior_variant = prompt.behavior_variant,
        behavior_override = prompt.behavior_override,
        prompt = prompt_text,
        context = context,
        source = prompt.source,
        enabled = prompt.enabled,
        description = prompt.description,
        id = prompt.id,
        include_book_context = prompt.include_book_context,
        skip_language_instruction = prompt.skip_language_instruction,
        skip_domain = prompt.skip_domain,
        temperature = temperature,
        extended_thinking = prompt.extended_thinking,
        thinking_budget = prompt.thinking_budget,
        reasoning_config = prompt.reasoning_config,
        provider = prompt.provider,
        model = prompt.model,
        has_override = false,
        -- Context extraction flags
        use_book_text = prompt.use_book_text,
        use_highlights = prompt.use_highlights,
        use_annotations = prompt.use_annotations,
        use_reading_progress = prompt.use_reading_progress,
        use_reading_stats = prompt.use_reading_stats,
        use_notebook = prompt.use_notebook,
        -- Document cache reference flags
        use_xray_cache = prompt.use_xray_cache,
        use_analyze_cache = prompt.use_analyze_cache,
        use_summary_cache = prompt.use_summary_cache,
        -- Requirement flags
        requires_open_book = prompt.requires_open_book,
        -- View mode flags
        translate_view = prompt.translate_view,
        compact_view = prompt.compact_view,
        dictionary_view = prompt.dictionary_view,
        minimal_buttons = prompt.minimal_buttons,
        -- Duplication control
        no_duplicate = prompt.no_duplicate,
        -- Local handler (no AI call)
        local_handler = prompt.local_handler,
        -- Menu flags
        in_quick_actions = prompt.in_quick_actions,
        in_reading_features = prompt.in_reading_features,
        in_highlight_menu = prompt.in_highlight_menu,
        in_dictionary_popup = prompt.in_dictionary_popup,
        -- Web search
        enable_web_search = prompt.enable_web_search,
    }

    -- Apply builtin action overrides if this is a builtin action
    if prompt.source == "builtin" and prompt.id then
        local override = overrides[group .. ":" .. prompt.id]
        if override then
            Overrides.apply(entry, override)
        end
    end
    return entry
end

-- The first occurrence of a title from a given source determines the override
-- key, even when the editor displays the compound context "both".
function Catalog.collect(groups, overrides, resolveTemplate)
    local prompts, seen = {}, {}
    for _, context in ipairs({ "highlight", "book", "multi_book", "general" }) do
        for _, prompt in ipairs(groups[context]) do
            local key = prompt.text .. "|" .. (prompt.source or "")
            if not seen[key] then
                table.insert(prompts, entryFor(prompt, context, overrides, resolveTemplate))
                seen[key] = true
            end
        end
    end
    return prompts
end

return Catalog
