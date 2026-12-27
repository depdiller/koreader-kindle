-- Run from the repository root with luajit tools/test-koa-vocab-contract.lua.
package.path = "addons/plugins/koassistant.koplugin/?.lua;" .. package.path
local function identity(text) return text end
package.loaded.koassistant_gettext = identity
package.loaded["ffi/util"] = { template = function(text, value)
    return (text:gsub("%%1", function() return value end))
end }
package.loaded.koassistant_languages = {
    detectFromKOReader = function() return "German" end,
    getDisplay = identity,
}
local behaviorLoads = 0
local function behaviors()
    behaviorLoads = behaviorLoads + 1
    return { full = { name = "Full", text = "Detailed", source = "builtin" } }
end
package.loaded.behavior_loader = { loadBuiltin = behaviors, loadAll = behaviors }

local function ids(items)
    local names = {}
    for _, item in ipairs(items) do table.insert(names, item.id or item.type) end
    return table.concat(names, " ")
end

local function actions()
    local actions = require("prompts.actions")
    local templates = require("prompts.templates")
    local total = 0
    for context, group in pairs(actions.getAllBuiltin()) do
        for key, action in pairs(group) do
            assert(action == actions.getById(key), context .. "." .. key)
            if action.template then assert(templates.get(action.template), action.template) end
            total = total + 1
        end
    end
    assert(total == 42)
    assert(actions.getById("deep").id == "dictionary_deep")
    local flags = actions.inferOpenBookFlags("{xray_cache}")
    assert(flags.use_xray_cache and flags.use_highlights and flags.use_book_text)
    assert(not actions.checkRequirements(flags, { has_open_book = false }))
    assert(actions.checkRequirements(flags, {}))
    local rendered = templates.renderForAction(actions.highlight.explain, "highlight", { highlighted_text = "25%" })
    assert(rendered:find("Explain this passage:\n\n25%", 1, true))
    assert(rendered:find(templates.CONCISENESS_NUDGE, 1, true))

    local xray = actions.book.xray
    assert(xray.prompt ~= xray.complete_prompt and xray.doi_prompt ~= xray.doi_complete_prompt)
    for _, academic in ipairs({ true, false }) do
        local section = actions.buildSectionXrayPrompt("Section 25%", "pp. 31–57", academic)
        local kind = academic and "paper" or "document"
        assert(section:find('Analyzing section "Section 25%" (pp. 31–57) of the ' .. kind, 1, true))
        assert(not section:find("__SCOPE_LINE__", 1, true))
        assert(section:find("{full_document_section}", 1, true))
    end

    -- The public slash and dot imports historically construct distinct mutable catalogs.
    actions.highlight.explain.text = "changed"
    actions.special.translate.api_params.max_tokens = 1
    templates.highlight.explain = "changed"
    assert(require("prompts/actions").highlight.explain.text == "Explain")
    assert(require("prompts/templates").highlight.explain ~= "changed")
    package.loaded["prompts.actions"] = nil
    package.loaded.koassistant_gettext = function(s) return "localized " .. s end
    local fresh = require("prompts.actions")
    assert(fresh.highlight.explain.text == "localized Explain")
    assert(fresh.special.translate.api_params.max_tokens == 8192)
    package.loaded.koassistant_gettext = identity
end

local function system()
    local prompts = require("prompts.system_prompts")
    local templates = require("prompts.templates")
    local config = {
        behavior_variant = "full", domain_context = "domain",
        output_format = "plain_text", response_language = "French", book_metadata = { doi = "paper" },
    }
    local block = prompts.buildAnthropicSystemArray(config)[1]
    assert(block.label == "behavior+domain+language+format" and #block.debug_components == 4)
    assert(block.cache_control.type == "ephemeral" and block.text == prompts.buildFlattenedPrompt(config))
    local unified = prompts.buildUnifiedSystem(config)
    assert(unified.components.language:find("Respond in French.", 1, true))
    assert(unified.components.research == templates.RESEARCH_NUDGE)
    assert(unified.text == table.concat({
        "Detailed\n\n---\n\ndomain", unified.components.language,
        prompts.buildFormatInstruction("plain_text"), templates.RESEARCH_NUDGE,
    }, "\n\n"))
    config.skip_language_instruction, config.skip_format_instruction = true, true
    config.book_metadata, config.enable_caching = nil, false
    assert(prompts.buildUnifiedSystem(config).text == "Detailed\n\n---\n\ndomain")
    block = prompts.buildAnthropicSystemArray(config)[1]
    assert(not block.cache_control and block.label == "behavior+domain+language")
    assert(behaviorLoads == 1)
    local other = require("prompts/system_prompts")
    assert(other.getBehavior("full") == "Detailed" and behaviorLoads == 2)
    prompts.clearBehaviorCache()
    assert(other.getBehavior("full") == "Detailed" and behaviorLoads == 2)
    assert(prompts.getBehavior("full") == "Detailed" and behaviorLoads == 3)
end

local function settings()
    local schema = require("koassistant_settings_schema")
    assert(ids(schema.items) == "chat_about_book new_general_chat chat_history browse_notebooks browse_artifacts "
        .. "multi_book_actions reading_features provider model api_keys temperature display_settings chat_settings "
        .. "ai_language_settings dictionary_settings translate_settings highlight_settings actions_and_prompts "
        .. "notebooks privacy_data koreader_integration backup_and_reset advanced about auto_check_updates check_updates")
    assert(ids(schema:getItemById("reasoning_submenu").items) ==
        "info enable_reasoning anthropic_adaptive anthropic_effort anthropic_reasoning reasoning_budget "
        .. "gemini_reasoning reasoning_depth gemini_thinking_budget openai_reasoning reasoning_effort "
        .. "zai_reasoning deepseek_reasoning openrouter_reasoning openrouter_effort sambanova_reasoning "
        .. "show_reasoning_indicator info openai_always_on_effort xai_effort perplexity_effort groq_effort "
        .. "together_effort fireworks_effort")
    local plugin = { settings = { readSetting = function() return {} end } }
    assert(schema:getItemById("interaction_languages").text_func(plugin) == "Your Languages: German (auto)")
    assert(schema:getItemById("highlight_bypass_action").text_func(plugin) == "Bypass Action: Translate")
    assert(schema.getDefaults()["features.output_format"] == "markdown")
    local restored = schema.applyDefaults({ output_format = "plain_text" }, { "features.output_format" })
    assert(restored.output_format == "plain_text" and restored.behavior_migrated)
    assert(not schema:validateSetting("enable_reasoning", "false"))
    assert(schema:validateSetting("enable_reasoning", false))
    schema:getItemById("output_format").options[1].value = "changed"
    package.loaded.koassistant_settings_schema = nil
    assert(require("koassistant_settings_schema"):getItemById("output_format").options[1].value == "markdown")
end

local function models()
    local lists = require("koassistant_model_lists")
    local limits = require("model_constraints")
    assert(#lists.getAllProviders() == 18 and lists.openai[1] == "gpt-5.4")
    assert(not lists.getModelForTier("cohere", "reasoning", false))
    assert(lists.getModelForTier("cohere", "reasoning") == lists._tiers.flagship.cohere)
    assert(limits.supportsCapability("anthropic", "claude-sonnet-4-6-latest", "adaptive_thinking"))
    assert(not limits.supportsCapability("anthropic", "claude-sonnet-4-5", "adaptive_thinking"))
    assert(limits.clampMaxTokens("deepseek", "deepseek-chat", 9000) == 8192)
    local params, changes = limits.apply("openai", "gpt-5-mini", { temperature = 0.1 })
    assert(params.temperature == 1 and changes.temperature.from == 0.1)
    lists.openai[1], limits.openai["gpt-5"].temperature = "changed", 2
    package.loaded.koassistant_model_lists, package.loaded.model_constraints = nil, nil
    assert(require("koassistant_model_lists").openai[1] == "gpt-5.4")
    assert(require("model_constraints").openai["gpt-5"].temperature == 1)
end

actions()
system()
settings()
models()
print("KOAssistant catalog order, prompts, model limits and independent reloads verified")
