local _ = require("koassistant_gettext")
local ConfigHelper = require("koassistant_config_helper")
local logger = require("logger")
local AsyncPipe = require("koassistant_async_pipe")
local json = require("json")
local DebugUtils = require("koassistant_debug_utils")

--- Handle non-streaming background request with cancellable loading dialog
--- Uses subprocess to avoid blocking the UI
--- @param background_fn function: The background request function from handler
--- @param provider string: Provider name for error messages
--- @param on_complete function: Callback with (success, content, error, reasoning, web_search_used)
--- @param response_parser function: Function to parse JSON response to content
--- @param config table: Configuration with model info and optional loading_message
return function(background_fn, provider, on_complete, response_parser, config)
    local UIManager = require("ui/uimanager")
    local InfoMessage = require("ui/widget/infomessage")
    local BaseHandler = require("koassistant_api.base")
    local T = require("ffi/util").template

    local PROTOCOL_NON_200 = BaseHandler.PROTOCOL_NON_200

    local loading_dialog, cancel_query
    local completed = false
    local user_cancelled = false

    -- Handle completion
    local function finish(success_flag, content, err, reasoning, web_search_used)
        if completed then return end
        completed = true
        if cancel_query then
            cancel_query()
            cancel_query = nil
        end
        if loading_dialog then
            loading_dialog.dismiss_callback = nil
            UIManager:close(loading_dialog)
            loading_dialog = nil
        end
        if on_complete then
            if user_cancelled then
                UIManager:nextTick(on_complete, success_flag, content, err, reasoning, web_search_used)
            else
                on_complete(success_flag, content, err, reasoning, web_search_used)
            end
        end
    end

    -- Build loading message - use custom message or match showLoadingDialog format
    local loading_text
    if config and config.features and config.features.loading_message then
        loading_text = config.features.loading_message
    else
        -- Match format from koassistant_dialogs.lua showLoadingDialog
        local status_lines = {}
        local provider_name = config and config.features and config.features.provider or provider or "AI"
        local model = ConfigHelper:getModelInfo(config) or config and config.model or "default"
        table.insert(status_lines, string.format("%s: %s", provider_name:gsub("^%l", string.upper), model))

        -- Check for reasoning/thinking enabled using computed api_params
        -- These are set by buildUnifiedRequestConfig based on action overrides and global settings
        if config and config.api_params then
            -- Anthropic: thinking, OpenAI: reasoning, Gemini: thinking_level
            if config.api_params.thinking or config.api_params.reasoning or config.api_params.thinking_level then
                table.insert(status_lines, _("Reasoning enabled"))
            end
        end

        -- Show action name if available
        if config and config.features and config.features.loading_action_name then
            table.insert(status_lines, config.features.loading_action_name)
        end

        local base_text = table.concat(status_lines, "\n") .. "\n\n"
        loading_text = base_text .. _("Loading...")
    end

    -- Create loading dialog with cancel button
    loading_dialog = InfoMessage:new{
        text = loading_text,
        dismissable = true,
    }
    loading_dialog.dismiss_callback = function()
        user_cancelled = true
        -- UIManager is already closing this dialog.
        loading_dialog = nil
        finish(false, nil, _("Request cancelled by user."))
    end
    UIManager:show(loading_dialog)
    UIManager:forceRePaint()

    local function processResponse(full_response)
        -- The child appends transport errors on a separate line. The marker may appear in answer text.
        local marker_pos = full_response:find("\n" .. PROTOCOL_NON_200, 1, true)
        if marker_pos then marker_pos = marker_pos + 1 end
        if marker_pos then
            -- Try to extract detailed error from JSON body (before the marker)
            local body = full_response:sub(1, marker_pos - 1):match("^%s*(.-)%s*$")
            if body and #body > 0 then
                local decode_ok, j = pcall(json.decode, body)
                if decode_ok and type(j) == "table" then
                    local err = type(j.error) == "table" and j.error.message or j.error
                    if type(err) ~= "string" then err = j.message end
                    if type(err) == "string" and err ~= "" then
                        finish(false, nil, err)
                        return
                    end
                end
            end
            -- Fallback to status line from marker
            local err_msg = full_response:sub(marker_pos + #PROTOCOL_NON_200)
            if err_msg then
                err_msg = err_msg:gsub("^%s*", ""):gsub("%s*$", "")  -- trim
            end
            finish(false, nil, err_msg ~= "" and err_msg or "Request failed")
            return
        end

        -- Parse JSON response
        local ok, parsed = pcall(json.decode, full_response)
        if not ok or type(parsed) ~= "table" then
            logger.warn("Failed to parse non-streaming response from", provider)
            finish(false, nil, "Failed to parse response from " .. provider)
            return
        end

        -- Debug: Print token usage
        if config and config.features and config.features.debug then
            pcall(DebugUtils.printUsage, provider, parsed)
        end

        -- Use response parser to extract content
        if response_parser then
            local parser_ok, parse_success, content, reasoning, web_search_used = pcall(response_parser, parsed)
            if not parser_ok then
                logger.warn("Failed to process non-streaming response:", parse_success)
                finish(false, nil, _("Failed to parse the AI response"))
            elseif parse_success then
                finish(true, content, nil, reasoning, web_search_used)
            else
                finish(false, nil, content)  -- content is error message when parse fails
            end
        else
            -- Fallback: just return the parsed response
            finish(true, parsed, nil)
        end
    end

    local function fail(stage, detail)
        logger.warn("AI background request failed:", stage, detail)
        local message = stage == "start" and _("Failed to start subprocess for request")
            or _("Failed to read the AI response")
        finish(false, nil, message)
    end
    local stage, detail
    cancel_query, stage, detail = AsyncPipe.start(background_fn, function(ok, response, err)
        if ok then
            processResponse(response)
        else
            fail(response, err)
        end
    end)
    if not cancel_query then fail(stage, detail) end
end
