local ChatGPTViewer = require("koassistant_chatgptviewer")
local ChatHistoryManager = require("koassistant_chat_history_manager")
local Compose = require("koassistant_compose")
local ConfigHelper = require("koassistant_config_helper")
local InfoMessage = require("ui/widget/infomessage")
local MessageHistory = require("koassistant_message_history")
local Request = require("koassistant_request")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local answerWindows = require("koassistant_ui.answer_windows")
local buildUnifiedRequestConfig = require("koassistant.dialogs.request")
local newChatSave = require("koassistant_chat_save")
local transport = require("koassistant_gpt_query")
local scheduleSave = require("koassistant.dialogs.save").schedule

return function(session)
    local ui_instance, plugin = session.ui, session.plugin
    local configuration, compose_state = session.configuration, session.compose_state
    local highlighted_text, book_metadata = session.highlight, session.book
    local launch_context, document_path = session.launch, session.path
    local xray_context_prefix, focused = session.prefix, session.focused
    return function()
        -- The focused composer needs a question. The action picker can send a passage alone.
        local composer = session.dialog
        if compose_state.pending or compose_state.dialog ~= composer or not compose_state.source.valid() then return end
        local typed_text = composer:getInputText()
        if (not typed_text or not typed_text:find("%S")) and (focused or not highlighted_text) then
            UIManager:show(InfoMessage:new{
                text = focused and _("Type a question first.")
                    or _("Type a message first, or tap an action button."),
                timeout = 2,
            })
            return
        end
        local configuration = Request.snapshot(configuration)
        local attempt = Compose.begin(compose_state, focused, session.ports.firstAnswer(ui_instance),
            answerWindows.shown, configuration.features)
        local keyboard_visible = composer:isKeyboardVisible()
        if focused then
            composer:onCloseKeyboard()
        else
            UIManager:close(composer)
        end
        -- Note: Loading dialog now handled by handleNonStreamingBackground in gpt_query.lua
        UIManager:scheduleIn(0.1, function()
            if not attempt.ready() then return end
            -- NEW ARCHITECTURE (v0.5.2+): Unified request config for all providers
            -- System prompt and domain are built by buildUnifiedRequestConfig

            -- Get domain context if a domain is selected (for passing to buildUnifiedRequestConfig)
            local domain_id = session.domain
            local domain_context = nil
            if domain_id then
                local DomainLoader = require("domain_loader")
                -- Get custom domains from configuration for lookup
                local custom_domains = configuration and configuration.features and configuration.features.custom_domains or {}
                local domain = DomainLoader.getDomainById(domain_id, custom_domains)
                if domain then
                    domain_context = domain.context
                end
            end

            -- Create history WITHOUT system prompt (system is in config.system)
            -- No prompt_action for Send — title uses user question or highlight directly
            local history = MessageHistory:new(nil, nil)

            history.domain = domain_id
            Compose.addQuestion(history, configuration.features, typed_text, highlighted_text, book_metadata, xray_context_prefix)

            -- Build unified request config for ALL providers
            -- No action specified, uses global behavior setting
            buildUnifiedRequestConfig(configuration, domain_context, nil, plugin)

            -- Callback to handle response (for both streaming and non-streaming)
            local function onResponseReady(success, answer, err, reasoning, web_search_used, partial, stopped)
                local outcome = attempt.finish(success, answer)
                if not outcome then return end
                local active_composer = compose_state.dialog
                if outcome ~= "error" then
                    history:addAssistantMessage(answer, ConfigHelper:getModelInfo(configuration), reasoning, ConfigHelper:buildDebugInfo(configuration), web_search_used)
                    if outcome == "save" then
                        local writer = newChatSave(ChatHistoryManager:new(), ui_instance, history, {
                            highlight = highlighted_text, book = book_metadata, launch = launch_context,
                        })
                        scheduleSave(writer, configuration, document_path, history, compose_state.source.valid)
                        return
                    end
                    if focused then UIManager:close(active_composer) end
                    session.ports.showResponse(_("Chat"), history, highlighted_text, configuration,
                        document_path, plugin, book_metadata, launch_context, ui_instance,
                        nil, nil, compose_state.source.valid)
                else
                    if focused then
                        if keyboard_visible then active_composer:onShowKeyboard() end
                        if partial then
                            ChatGPTViewer.showPartialResponse(partial, {
                                composer = active_composer, err = err, stopped = stopped,
                                retry = function()
                                    local current = attempt.retry()
                                    local button = current and current.button_table:getButtonById("send")
                                    if button then button.callback() end
                                end,
                            })
                            return
                        end
                    end
                    UIManager:show(InfoMessage:new{
                        text = _("Error: ") .. (err or "Unknown error"),
                        timeout = 3
                    })
                end
            end

            -- Get initial response with callback
            local result = transport.query(history:getMessages(), configuration, onResponseReady, plugin and plugin.settings)
            -- If not streaming, callback was already invoked
        end)
    end
end
