local _ = require("koassistant_gettext")
local Languages = require("koassistant_languages")
local Templates = require("prompts.templates")

local SystemPrompts = {}

local PLAIN_TEXT_FORMAT_INSTRUCTION = [[Format your response as structured plain text, NOT markdown. Follow these rules:
- Use ALL CAPS for top-level headings
- Use Title Case followed by a line of dashes for sub-headings
- Use dash + two spaces for bullet points (e.g., "-  item")
- Use numbers for sequential steps (e.g., "1.  step")
- Indent code by four spaces instead of using code fences
- Use ALL CAPS for emphasis instead of bold/italic markers
- Use "NOTE:", "WARNING:", "TIP:" prefixes for callouts
- Write URLs in full on their own line with a label prefix
- Never use markdown syntax like #, **, *, `, ```, >, etc.
CRITICAL: Your output must contain zero markdown. No **, no *, no #, no `, no ```. If you would write **word**, write WORD instead.]]

-- Cache for loaded behaviors (cleared on reload)
local _builtin_cache = nil
local _all_cache = nil

-- Get built-in behaviors (cached)
local function getBuiltinBehaviors()
    if _builtin_cache then
        return _builtin_cache
    end
    local BehaviorLoader = require("behavior_loader")
    _builtin_cache = BehaviorLoader.loadBuiltin()
    return _builtin_cache
end

-- Get all behaviors from builtin + user folders (cached)
local function getAllFileBehaviors()
    if _all_cache then
        return _all_cache
    end
    local BehaviorLoader = require("behavior_loader")
    _all_cache = BehaviorLoader.loadAll()
    return _all_cache
end

-- Clear behavior cache (call when behaviors might have changed)
function SystemPrompts.clearBehaviorCache()
    _builtin_cache = nil
    _all_cache = nil
end

require("koassistant.catalog.system.behaviors")(SystemPrompts, getBuiltinBehaviors, getAllFileBehaviors)
require("koassistant.catalog.system.preferences")(SystemPrompts, getBuiltinBehaviors)
require("koassistant.catalog.system.language")(SystemPrompts, Languages)

function SystemPrompts.buildFormatInstruction(output_format)
    if output_format == "plain_text" then
        return PLAIN_TEXT_FORMAT_INSTRUCTION
    end
    return nil
end

-- Get combined cacheable content (behavior + domain)
-- This is what should be cached in Anthropic requests
-- @param behavior_text: Resolved behavior text (or nil if disabled)
-- @param domain_context: Optional domain context string
-- @return string or nil: Combined content for caching
function SystemPrompts.getCacheableContent(behavior_text, domain_context)
    local has_behavior = behavior_text and behavior_text ~= ""
    local has_domain = domain_context and domain_context ~= ""

    if has_behavior and has_domain then
        return behavior_text .. "\n\n---\n\n" .. domain_context
    elseif has_behavior then
        return behavior_text
    elseif has_domain then
        return domain_context
    end

    return nil  -- Nothing to cache
end

local function resolve(config)
    return SystemPrompts.resolveBehavior({
        behavior_override = config.behavior_override,
        behavior_variant = config.behavior_variant,
        global_variant = config.global_variant,
        custom_ai_behavior = config.custom_ai_behavior,
        custom_behaviors = config.custom_behaviors,
    })
end

local function append(content, instruction)
    if not instruction then return content end
    if not content then return instruction end
    return content .. "\n\n" .. instruction
end

local function formatInstruction(config)
    if not config.skip_format_instruction then
        return SystemPrompts.buildFormatInstruction(config.output_format)
    end
end

local function languageInstruction(config)
    local langs = config.interaction_languages or config.user_languages
    return SystemPrompts.buildLanguageInstruction(langs, config.primary_language)
end

-- Labels describe active settings. Debug entries contain only the actual text.
local function debugBlock(content, behavior, source, domain, language, format)
    local labels, components = {}, {}
    local function add(name, enabled, text)
        if enabled then
            table.insert(labels, name)
            if text then table.insert(components, { name = name, text = text }) end
        end
    end
    add("behavior", source ~= "none", behavior)
    add("domain", domain and domain ~= "", domain)
    add("language", language ~= nil, language)
    add("format", format ~= nil, format)
    return {
        type = "text",
        text = content,
        label = #labels > 0 and table.concat(labels, "+") or nil,
        debug_components = components,
    }
end

function SystemPrompts.buildAnthropicSystemArray(config)
    config = config or {}
    local behavior, source = resolve(config)
    local language = languageInstruction(config)
    local content = SystemPrompts.getCacheableContent(behavior, config.domain_context)
    content = append(content, language)
    local format = formatInstruction(config)
    content = append(content, format)
    if not content then return {} end

    local block = debugBlock(content, behavior, source, config.domain_context, language, format)
    if config.enable_caching ~= false then block.cache_control = { type = "ephemeral" } end
    return { block }
end

function SystemPrompts.buildFlattenedPrompt(config)
    config = config or {}
    local behavior = resolve(config)
    local content = SystemPrompts.getCacheableContent(behavior, config.domain_context)
    local language = languageInstruction(config)
    content = content and (content .. "\n\n" .. language) or language
    return append(content, formatInstruction(config)) or ""
end

-- Only the unified request takes an action's language override and DOI into account.
function SystemPrompts.buildUnifiedSystem(config)
    config = config or {}
    local behavior_text, behavior_source = resolve(config)
    local language_instruction
    if not config.skip_language_instruction then
        local langs = config.interaction_languages or config.user_languages
        language_instruction = SystemPrompts.buildLanguageInstruction(
            langs, config.primary_language, config.response_language
        )
    end
    local content = SystemPrompts.getCacheableContent(behavior_text, config.domain_context)
    content = append(content, language_instruction)
    local format_instruction = formatInstruction(config)
    content = append(content, format_instruction)

    local research_nudge
    if config.book_metadata and config.book_metadata.doi and Templates and Templates.RESEARCH_NUDGE then
        research_nudge = Templates.RESEARCH_NUDGE
        content = append(content, research_nudge)
    end

    return {
        text = content or "",
        enable_caching = config.enable_caching ~= false,
        components = {
            behavior = (behavior_source ~= "none") and behavior_text or nil,
            domain = config.domain_context,
            language = language_instruction,
            format = format_instruction,
            research = research_nudge,
        },
    }
end

return SystemPrompts
