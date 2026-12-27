local Overrides = {}

local options = {
    "temperature", "reasoning_config", "extended_thinking", "thinking_budget",
    "provider", "model", "behavior_variant", "behavior_override",
}

local flags = {
    "skip_language_instruction", "skip_domain", "include_book_context",
    "use_book_text", "use_highlights", "use_annotations", "use_reading_progress",
    "use_reading_stats", "use_notebook", "translate_view", "compact_view",
    "dictionary_view", "minimal_buttons",
}

function Overrides.apply(entry, override)
    entry.has_override = true
    for _, field in ipairs(options) do
        if override[field] then
            entry[field] = override[field]
        end
    end
    -- False explicitly turns off a flag enabled by the base action.
    for _, field in ipairs(flags) do
        if override[field] ~= nil then
            entry[field] = override[field]
        end
    end
end

function Overrides.initial(prompt, base, nearby_key, nearby)
    local state = {
        prompt = prompt,
        nearby_key = nearby_key,
        nearby = nearby,
        original_nearby = nearby,
        enable_web_search = prompt.enable_web_search,
        enable_web_search_base = base and base.enable_web_search,
    }
    for _, field in ipairs(options) do
        state[field] = prompt[field]
    end
    state.behavior_override = state.behavior_override or ""
    for _, field in ipairs(flags) do
        state[field] = prompt[field] or false
        state[field .. "_base"] = base and base[field] or false
    end
    return state
end

function Overrides.changes(state)
    local override = {}
    local has_any = false
    for _, field in ipairs(options) do
        local value = state[field]
        if value and (field ~= "behavior_override" or value ~= "") then
            override[field] = value
            has_any = true
        end
    end
    for _, field in ipairs(flags) do
        if state[field] ~= (state[field .. "_base"] or false) then
            override[field] = state[field]
            has_any = true
        end
    end

    -- Save enable_web_search if it differs from base (tri-state: nil/true/false)
    -- Use "global" sentinel to represent overriding to nil (follow global)
    if state.enable_web_search ~= state.enable_web_search_base then
        if state.enable_web_search == nil then
            override.enable_web_search = "global"  -- Sentinel: reset to follow global
        else
            override.enable_web_search = state.enable_web_search
        end
        has_any = true
    end
    return override, has_any
end

return Overrides
