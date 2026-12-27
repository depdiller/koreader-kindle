local _ = require("koassistant_gettext")
local SystemPrompts = require("prompts/system_prompts")
local Actions = require("prompts/actions")

local DetailText = {}

function DetailText.describe(self, prompt)
    local source_text
    if prompt.source == "builtin" then
        source_text = _("Built-in")
    elseif prompt.source == "config" then
        source_text = _("Custom (custom_actions.lua)")
    elseif prompt.source == "ui" then
        source_text = _("User-defined (UI)")
    else
        source_text = prompt.source or _("Unknown")
    end

    -- Determine behavior display text
    local behavior_text
    if prompt.behavior_override and prompt.behavior_override ~= "" then
        behavior_text = _("Custom: ") .. prompt.behavior_override
    elseif prompt.behavior_variant == "none" then
        behavior_text = _("None (disabled)")
    elseif prompt.behavior_variant then
        -- Look up the behavior name from built-ins
        local behavior = SystemPrompts.getBehaviorById(prompt.behavior_variant, nil)
        if behavior then
            behavior_text = behavior.name
        else
            behavior_text = prompt.behavior_variant  -- Fallback to ID
        end
    else
        behavior_text = _("(Use global setting)")
    end

    -- Temperature display
    local temp_text = prompt.temperature and string.format("%.1f", prompt.temperature) or _("Global")

    -- Reasoning display (handles both legacy and new format)
    local thinking_text = self:getReasoningDisplayText(prompt)

    -- Provider/model display
    local provider_text = prompt.provider or _("Global")
    local model_text = prompt.model or _("Global")

    -- Build info text with organized sections
    -- Basic info
    local info_text = prompt.text

    -- Description (if available)
    if prompt.description and prompt.description ~= "" then
        info_text = info_text .. "\n\n" .. prompt.description
    end

    -- Note about open book requirement (shown prominently at top)
    -- Uses dynamic inference from flags, not just explicit requires_open_book
    if Actions.requiresOpenBook(prompt) then
        info_text = info_text .. "\n\n" .. _("(Only available when reading, not from file browser)")
    end

    info_text = info_text .. string.format(
        "\n\n%s: %s\n%s: %s\n%s: %s",
        _("Context"), self:getContextDisplayName(prompt.context),
        _("Source"), source_text,
        _("Status"), prompt.enabled and _("Enabled") or _("Disabled")
    )

    if prompt.local_handler then
        -- Local handler actions don't use AI — skip flags, AI settings, and prompt sections
        info_text = info_text .. "\n\n" .. _("This is a local action — no AI call is made.")
    else
        -- Flags section (grouped together)
        info_text = info_text .. "\n\n" .. _("─── Flags ───")

        -- Skip language/domain
        local skip_lang_text = prompt.skip_language_instruction and _("Yes") or _("No")
        local skip_domain_text = prompt.skip_domain and _("Yes") or _("No")
        info_text = info_text .. "\n" .. _("Skip Language") .. ": " .. skip_lang_text
        info_text = info_text .. "  |  " .. _("Skip Domain") .. ": " .. skip_domain_text

        -- Include book info (for highlight contexts)
        if self:contextIncludesHighlight(prompt.context) then
            local book_context_text = prompt.include_book_context and _("Yes") or _("No")
            info_text = info_text .. "\n" .. _("Include Book Info") .. ": " .. book_context_text
        end

        -- Book text extraction (for contexts that can run in reading mode)
        -- Note: Lightweight data (progress, highlights, annotations, stats) is always available
        if self:canUseTextExtraction(prompt) then
            local book_text_status = prompt.use_book_text and _("Yes") or _("No")
            info_text = info_text .. "\n" .. _("Allow text extraction") .. ": " .. book_text_status
        end

        -- Web search override
        local web_search_text
        if prompt.enable_web_search == true then
            web_search_text = _("Always")
        elseif prompt.enable_web_search == false then
            web_search_text = _("Never")
        else
            web_search_text = _("Global")
        end
        info_text = info_text .. "\n" .. _("Web Search") .. ": " .. web_search_text

        -- AI Settings section
        info_text = info_text .. "\n\n" .. _("─── AI Settings ───")
        info_text = info_text .. "\n" .. _("Temperature") .. ": " .. temp_text
        info_text = info_text .. "\n" .. _("Reasoning") .. ": " .. thinking_text
        info_text = info_text .. "\n" .. _("Provider/Model") .. ": " .. provider_text .. " / " .. model_text
        info_text = info_text .. "\n" .. _("AI Behavior") .. ": " .. behavior_text

        -- Prompt section (at the end since it's longest)
        info_text = info_text .. "\n\n" .. _("─── Action Prompt ───") .. "\n" .. (prompt.prompt or _("(None)"))

    end
    return info_text
end

return DetailText
