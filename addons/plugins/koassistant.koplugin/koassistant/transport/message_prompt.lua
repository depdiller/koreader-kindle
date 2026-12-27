local replace_placeholder = require("koassistant.transport.placeholder")

return function(params, data, Templates, log_warn, insertSource)
    local prompt = params.prompt or {}
    local templates_getter = params.templates_getter
    -- Get the action prompt template
    -- Actions can have either `prompt` (direct text) or `template` (reference to templates.lua)
    local user_prompt = prompt.prompt
    if not user_prompt and prompt.template then
        -- Resolve template reference
        if templates_getter then
            user_prompt = templates_getter(prompt.template)
        else
            -- Try to load Templates module (works in plugin context)
            local ok, _Templates = pcall(require, "prompts/templates")
            if ok and _Templates then
                user_prompt = _Templates.get(prompt.template)
            end
        end
    end
    if not user_prompt then
        log_warn("Action missing prompt field: " .. (prompt.text or "unknown"))
        user_prompt = ""
    end

    -- Strip markdown bold markers from prompt when plain_text output is active,
    -- so the model doesn't see ** in examples and mimic it in the response
    if params.output_format == "plain_text" then
        user_prompt = user_prompt:gsub("%*%*", "")
    end

    -- Substitute utility placeholders (conciseness/hallucination nudges)
    -- These are defined in Templates but used in both template and direct-prompt actions
    -- Hallucination nudge adapts: when web search is active, encourages searching before admitting
    if Templates then
        user_prompt = replace_placeholder(user_prompt, "{conciseness_nudge}", Templates.CONCISENESS_NUDGE or "")
        local hallucination_text = (data.web_search_active and Templates.HALLUCINATION_NUDGE_WEB)
            or Templates.HALLUCINATION_NUDGE or ""
        user_prompt = replace_placeholder(user_prompt, "{hallucination_nudge}", hallucination_text)
    end

    -- Substitute language placeholders early (applies to all contexts)
    -- Using replace_placeholder (find+sub) to avoid gsub escaping issues
    if data.translation_language then
        user_prompt = replace_placeholder(user_prompt, "{translation_language}", data.translation_language)
    end
    if data.dictionary_language then
        user_prompt = replace_placeholder(user_prompt, "{dictionary_language}", data.dictionary_language)
    end
    if data.dictionary_context_mode == "none" then
        -- Context explicitly disabled: strip lines with {context} and "In context" markers
        local lines = {}
        for line in (user_prompt .. "\n"):gmatch("([^\n]*)\n") do
            if not line:find("{context}", 1, true) and
               not line:find("In context", 1, true) then
                table.insert(lines, line)
            end
        end
        -- Remove trailing blank lines from stripped content
        while #lines > 0 and lines[#lines]:match("^%s*$") do
            table.remove(lines)
        end
        user_prompt = table.concat(lines, "\n")
    elseif data.context then
        user_prompt = insertSource(user_prompt, "{context}", data.context, "nearby", data.context)
    end

    -- Substitute context extraction placeholders (applies to all contexts)
    -- Using replace_placeholder to avoid issues with % in reading_progress
    if data.reading_progress then
        user_prompt = replace_placeholder(user_prompt, "{reading_progress}", data.reading_progress)
    end
    if data.progress_decimal then
        user_prompt = replace_placeholder(user_prompt, "{progress_decimal}", data.progress_decimal)
    end

    return user_prompt
end
