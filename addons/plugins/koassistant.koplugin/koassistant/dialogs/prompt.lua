local ChatGPTViewer = require("koassistant_chatgptviewer")
local MessageBuilder = require("message_builder")
local MessageHistory = require("koassistant_message_history")
local addBookContext = require("koassistant.dialogs.book")
local buildUnifiedRequestConfig = require("koassistant.dialogs.request")
local configurePrompt = require("koassistant.dialogs.configure")
local extractContext = require("koassistant.dialogs.extract")
local getAllPrompts = require("koassistant.dialogs.prompts").list
local getDomain = require("koassistant.dialogs.domain_context")
local getPromptContext = require("koassistant.dialogs.prompts").context
local makeHandler = require("koassistant.dialogs.complete")
local messageData = require("koassistant.dialogs.languages")
local readCache = require("koassistant.dialogs.read_cache")
local selectSources = require("koassistant.dialogs.sources")
local sendPrompt = require("koassistant.dialogs.send")

-- Helper function to build consolidated messages
-- Delegates to shared MessageBuilder module for consistency with test framework
-- @param prompt: The prompt definition
-- @param context: The context type (highlight, book, multi_book, general)
-- @param data: Context-specific data (highlighted_text, book_metadata, etc.)
-- @param system_prompt: Optional system prompt override
-- @param domain_context: Optional domain context text to prepend
-- @param using_new_format: If true, skip domain/system (they go in system array instead)
local function buildConsolidatedMessage(prompt, context, data, system_prompt, domain_context, using_new_format, output_format)
    return MessageBuilder.build({
        prompt = prompt,
        context = context,
        data = data,
        system_prompt = system_prompt,
        domain_context = domain_context,
        using_new_format = using_new_format,
        output_format = output_format,
    })
end

local function handlePredefinedPrompt(CONFIGURATION, prompt_type_or_action, highlightedText, ui, configuration, existing_history, plugin, additional_input, on_complete, book_metadata)
    -- Use passed configuration or fall back to global
    local config = configuration or CONFIGURATION

    -- Support both action object and prompt_type string
    -- This allows executeDirectAction to pass special actions (like translate) directly
    -- without requiring them to be in the ActionService cache
    local prompt
    if type(prompt_type_or_action) == "table" then
        -- Action object passed directly - use it
        prompt = prompt_type_or_action
    else
        -- String ID - look it up from ActionService
        local prompts, _ = getAllPrompts(config, plugin)
        prompt = prompts[prompt_type_or_action]
        if not prompt then
            local err = "Prompt '" .. prompt_type_or_action .. "' not found"
            if on_complete then
                on_complete(nil, err)
                return nil
            end
            return nil, err
        end
    end
    local temp_config = configurePrompt(prompt, config, highlightedText)

    -- Create history WITHOUT system prompt (we'll include it in the consolidated message)
    -- Pass prompt text for better chat naming
    local history = MessageHistory:new(nil, prompt.text)

    -- Store source data for title generation (avoids fragile regex on message content)
    -- Skip for book-level actions where highlightedText is synthetic book metadata (Title: X. Author: Y.)
    local is_book_level = config.features and config.features._is_book_level_action
    if highlightedText and highlightedText ~= "" and not is_book_level then
        history.source_highlight = highlightedText
    end
    -- For book-level actions with section scope, use section label for chat naming
    if is_book_level then
        local section_scope = config.features and (config.features._section_scope or config.features._section_xray)
        if section_scope and section_scope.label then
            history.source_highlight = section_scope.label
        end
    end
    if additional_input and additional_input ~= "" then
        history.source_input = additional_input
    end

    -- Determine context
    local context = getPromptContext(config)
    local message_data, xray_prefix = messageData(config, temp_config, highlightedText, additional_input)
    addBookContext(message_data, config, prompt, context, ui, highlightedText, book_metadata, prompt_type_or_action)
    local source_mode
    prompt, source_mode = selectSources(prompt, config, message_data)
    extractContext(prompt, config, message_data, ui, context)
    local domain_context, domain_id = getDomain(prompt, config)
    local using_cache, cached_progress_display, cache_file, cache_enabled
    prompt, using_cache, cached_progress_display, cache_file, cache_enabled = readCache(prompt, config, message_data, ui, source_mode)

    -- Determine if web search will be active for this request
    -- Per-action override takes priority, otherwise follow global setting
    -- Used by MessageBuilder to select web-aware hallucination nudge
    local action_ws = prompt and prompt.enable_web_search
    if action_ws ~= nil then
        message_data.web_search_active = action_ws
    else
        message_data.web_search_active = config.features and config.features.enable_web_search == true
    end

    -- Build and add the consolidated message
    -- System prompt and domain are now in config.system (unified approach)
    local output_format = config.features and config.features.output_format
    local consolidated_message, sources = buildConsolidatedMessage(prompt, context, message_data, nil, nil, true, output_format)
    for i = #sources, 1, -1 do
        if sources[i].kind == "nearby" and (xray_prefix
                or not ChatGPTViewer.hasNearbyText(highlightedText, sources[i].text)) then
            table.remove(sources, i)
        end
    end
    history:addUserMessage(consolidated_message, true, nil, sources)

    -- Store domain in history for saving with chat
    if domain_id then
        history.domain = domain_id
    end

    -- Build unified request config for ALL providers
    -- Pass the prompt/action object which contains behavior_variant/behavior_override
    local action = prompt._action or prompt  -- Use underlying action if available
    buildUnifiedRequestConfig(temp_config, domain_context, action, plugin)

    local handleResponse = makeHandler({
        prompt = prompt, action = action, original_action_id = prompt and prompt.id,
        config = config, temp_config = temp_config, history = history, plugin = plugin,
        message_data = message_data, additional_input = additional_input,
        using_cache = using_cache, cached_progress_display = cached_progress_display,
        cache_file = cache_file, cache_enabled = cache_enabled, source_mode = source_mode,
    }, on_complete)
    return sendPrompt(history, temp_config, config, message_data, plugin, handleResponse)
end

return handlePredefinedPrompt
