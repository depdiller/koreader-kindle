-- Overrides distinguish an explicit false from an omitted option for
-- extraction, language and view settings. The remaining fields are opt-in.
local optional = {
    "behavior_variant", "behavior_override", "temperature", "extended_thinking",
    "thinking_budget", "provider", "model", "reasoning_config",
}
local flags = {
    "skip_language_instruction", "skip_domain", "include_book_context",
    "use_book_text", "use_highlights", "use_annotations", "use_reading_progress",
    "use_reading_stats", "use_notebook", "compact_view", "dictionary_view",
    "translate_view", "minimal_buttons",
}

return function(action, override)
    if not override then return end
    action.has_override = true
    for _, key in ipairs(optional) do
        if override[key] then action[key] = override[key] end
    end
    for _, key in ipairs(flags) do
        if override[key] ~= nil then action[key] = override[key] end
    end
    if override.enable_web_search == "global" then
        action.enable_web_search = nil
    elseif override.enable_web_search ~= nil then
        action.enable_web_search = override.enable_web_search
    end
end
