local ChatGPTViewer = require("koassistant_chatgptviewer")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local cachedChoice = require("koassistant.dialogs.cached_choice")
local captureVocabularySource = require("koassistant.dialogs.vocabulary")
local showCached = require("koassistant.dialogs.cached_result")
local showSources = require("koassistant.dialogs.source_picker")

return function(session, action, action_id)
    local ui_instance, plugin = session.ui, session.plugin
    local configuration, compose_state = session.configuration, session.compose_state
    local highlighted_text, book_metadata = session.highlight, session.book
    local launch_context, document_path = session.launch, session.path
    local xray_context_prefix, prompt_type = session.prefix, session.prompt_type
    if not prompt_type and compose_state.dialog ~= session.dialog then return end
    local additional_input = session.dialog:getInputText()
    UIManager:close(session.dialog)

    local features = configuration.features or {}
    local vocabulary_entry
    if action.translate_view or features.translate_view then
        vocabulary_entry = captureVocabularySource(highlighted_text, ui_instance, features, book_metadata)
    end
    local function runAction()
        local current = session.ports.firstAnswer(ui_instance)
        UIManager:scheduleIn(0.1, function()
            if not current() then return end
            local function onPromptComplete(history, temp_config_or_error, partial, stopped)
                if not current() then return end
                if history then
                    local temp_config = temp_config_or_error
                    if showCached(action, plugin, ui_instance) then return end
                    session.ports.showResponse(_(action.text), history, highlighted_text, temp_config,
                        document_path, plugin, book_metadata, launch_context, ui_instance, vocabulary_entry)
                else
                    local error_msg = temp_config_or_error or "Unknown error"
                    if partial then
                        ChatGPTViewer.showPartialResponse(partial, { retry = runAction, err = error_msg, stopped = stopped })
                    else
                        UIManager:show(InfoMessage:new{
                            text = _("Error: ") .. action_id .. " - " .. error_msg,
                            timeout = 2
                        })
                    end
                end
            end

            -- Pass X-Ray context prefix to session.ports.prompt via transient flag
            if xray_context_prefix then
                configuration.features = configuration.features or {}
                configuration.features._xray_context_prefix = xray_context_prefix
            end

            session.ports.prompt(action_id, highlighted_text, ui_instance, configuration, nil, plugin, additional_input, onPromptComplete, book_metadata)
        end)
    end

    -- Pre-flight: block when declared requirements are unmet
    if plugin and plugin._checkRequirements then
        if plugin:_checkRequirements(action) then
            return
        end
    end
    if cachedChoice(action, action_id, configuration, plugin, ui_instance, runAction) then return end
    -- Pre-flight: show View/Update popup for other cached actions (without source_selection)
    if action.use_response_caching and not action.source_selection
            and plugin and plugin.showCacheActionPopup then
        local cache_opts
        local cfg_bm = configuration and configuration.features
            and configuration.features.book_metadata
        if cfg_bm and cfg_bm.file then
            cache_opts = {
                file = cfg_bm.file,
                book_title = cfg_bm.title,
                book_author = cfg_bm.author,
            }
        end
        plugin:showCacheActionPopup(action, action_id, runAction, cache_opts)
        return
    end

    -- Unified action popup for source_selection actions
    if action.source_selection and plugin and plugin._showUnifiedActionPopup then
        showSources(action, action_id, configuration, plugin, runAction)
        return
    end

    runAction()
end
