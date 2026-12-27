local Constants = require("koassistant_constants")

local Duplicate = {}

-- Generate a unique name for a duplicate action
-- If "Name Copy" exists, tries "Name Copy (2)", "Name Copy (3)", etc.
function Duplicate:generateUniqueDuplicateName(base_name)
    -- Must check ALL contexts since actions can have different contexts
    local all_names = {}
    for _i, context in ipairs(Constants.getAllContexts()) do
        local actions = self:getAllActions(context, true)  -- include_disabled = true
        for _j, action in ipairs(actions) do
            all_names[action.text] = true
        end
    end
    local candidate = base_name .. " Copy"

    -- Check if candidate exists
    local function nameExists(name)
        return all_names[name] == true
    end

    if not nameExists(candidate) then
        return candidate
    end

    -- Try with incrementing numbers
    local counter = 2
    while counter <= 100 do  -- Safety limit
        local numbered = base_name .. " Copy (" .. counter .. ")"
        if not nameExists(numbered) then
            return numbered
        end
        counter = counter + 1
    end

    -- Fallback with timestamp
    return base_name .. " Copy (" .. os.time() .. ")"
end

-- Returns a table suitable for the wizard state (NOT saved yet)
-- @param action: The action to duplicate
-- @return table: Duplicate action data
function Duplicate:createDuplicateAction(action)
    local duplicate = {
        text = self:generateUniqueDuplicateName(action.text or "Action"),
        context = action.context or "highlight",
        behavior_variant = action.behavior_variant,
        behavior_override = action.behavior_override,
        extended_thinking = action.extended_thinking,
        thinking_budget = action.thinking_budget,
        reasoning_config = action.reasoning_config,
        provider = action.provider,
        model = action.model,
        include_book_context = action.include_book_context,
        skip_language_instruction = action.skip_language_instruction,
        skip_domain = action.skip_domain,
        -- Web search override (tri-state: true/false/nil)
        enable_web_search = action.enable_web_search,
        -- Context extraction flags
        use_book_text = action.use_book_text,
        use_highlights = action.use_highlights,
        use_annotations = action.use_annotations,
        use_reading_progress = action.use_reading_progress,
        use_reading_stats = action.use_reading_stats,
        use_notebook = action.use_notebook,
        -- NOT copying artifact flags: use_response_caching, cache_as_*, use_*_cache,
        -- update_prompt, storage_key, source_selection (tightly coupled system)
        -- Requirements & blocking
        blocked_hint = action.blocked_hint,
        -- View mode flags
        translate_view = action.translate_view,
        compact_view = action.compact_view,
        dictionary_view = action.dictionary_view,
        minimal_buttons = action.minimal_buttons,
        -- Description
        description = action.description,
        -- NOT copying: id (auto-generated), source (will be "ui"), enabled (default true)
        -- NOT copying: requires_open_book (dynamically inferred from flags above)
        -- NOT copying: menu placement (in_dictionary_popup, in_highlight_menu, etc.)
    }

    -- Handle requires array (shallow copy to avoid shared reference)
    if action.requires then
        duplicate.requires = {}
        for _idx, req in ipairs(action.requires) do
            duplicate.requires[_idx] = req
        end
    end

    -- Handle prompt: copy directly if exists, or resolve from template
    if action.prompt then
        duplicate.prompt = action.prompt
    elseif action.template then
        -- For builtin actions with templates, resolve the template to prompt text
        local ok, Templates = pcall(require, "prompts/templates")
        if ok and Templates and Templates.get then
            duplicate.prompt = Templates.get(action.template)
        end
    end

    -- Handle temperature: check both top-level (from prompt entries) and api_params (from raw actions)
    if action.temperature then
        duplicate.temperature = action.temperature
    elseif action.api_params and action.api_params.temperature then
        duplicate.temperature = action.api_params.temperature
    end

    -- Handle max_tokens from api_params if present
    if action.api_params and action.api_params.max_tokens then
        duplicate.max_tokens = action.api_params.max_tokens
    end

    return duplicate
end

return Duplicate
