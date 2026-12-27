local Active = require("koassistant.viewer.active")
local ChatGPTViewer = require("koassistant_chatgptviewer")
local ConfigHelper = require("koassistant_config_helper")
local InfoMessage = require("ui/widget/infomessage")
local MessageHistory = require("koassistant_message_history")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local autoSaveResponse = require("koassistant.dialogs.save").auto
local transport = require("koassistant_gpt_query")

return function(history, temp_config, CONFIGURATION, plugin, highlightedText, writer, document_path, recreate_func)
    return function(viewer, question)
        -- Use the viewer's configuration (which may have been updated by expand)
        -- This is critical for compact→full view transition to work correctly
        local cfg = viewer.configuration or temp_config or CONFIGURATION

        -- Follow-up requests may use a different language from the original action.
        local request_config = {}
        for key, value in pairs(cfg) do request_config[key] = value end
        if cfg._system_options then
            local options = {}
            for key, value in pairs(cfg._system_options) do options[key] = value end
            options.response_language = cfg.features and cfg.features.response_language
            options.skip_language_instruction = false
            request_config.system = require("prompts.system_prompts").buildUnifiedSystem(options)
        end

        -- Apply session web search override if set on the viewer
        -- This allows per-query toggling of web search from the Reply dialog
        if viewer.session_web_search_override ~= nil then
            request_config.enable_web_search = viewer.session_web_search_override
        end

        -- Note: Loading dialog is now handled by handleNonStreamingBackground in gpt_query.lua
        -- which shows a cancellable dialog for non-streaming requests

        -- Function to update the viewer with new content
        local function updateViewer()
            -- Check if our global reference is still the same
            if Active.current() == viewer and not viewer._recreating then
                -- Always close the existing viewer
                Active.retire(viewer)

                -- Use viewer's configuration for replies (respects expand view changes)
                local viewer_cfg = viewer.configuration or temp_config or CONFIGURATION

                -- Create a new viewer with updated content
                local new_viewer = ChatGPTViewer:new {
                    title = _("Chat"),
                    text = history:createResultText(highlightedText, viewer_cfg),
                    configuration = viewer_cfg,  -- Use viewer's config to maintain state after expand
                    -- Scroll to last question if setting enabled AND this is a follow-up response
                    -- (This is for follow-up replies, so there should always be 2+ assistant messages here)
                    scroll_to_last_question = (viewer_cfg and viewer_cfg.features and viewer_cfg.features.scroll_to_last_message == true)
                        and history and history.getAssistantTurnCount and history:getAssistantTurnCount() > 1,
                    scroll_to_bottom = not ((viewer_cfg and viewer_cfg.features and viewer_cfg.features.scroll_to_last_message == true)
                        and history and history.getAssistantTurnCount and history:getAssistantTurnCount() > 1),
                    show_debug_in_chat = viewer.show_debug_in_chat,
                    _display_override = viewer._display_override,
                    reply_draft = viewer.reply_draft,
                    include_reply_nearby = viewer.include_reply_nearby,
                    -- Set BOTH property names for compatibility:
                    -- original_history: used by toggleDebugDisplay, toggleHighlightVisibility, etc.
                    -- _message_history: used by expandToFullView for text regeneration
                    original_history = history,
                    _message_history = history,
                    original_highlighted_text = highlightedText,
                    _vocabulary_entry = viewer._vocabulary_entry,
                    _vocabulary_parent = viewer._vocabulary_parent,
                    _plugin = viewer._plugin,  -- For text selection dictionary lookup
                    _ui = viewer._ui,  -- For text selection dictionary lookup
                    _recreate_func = recreate_func, -- For rotation handling
                    settings_callback = viewer.settings_callback,
                    update_debug_callback = viewer.update_debug_callback,
                    onAskQuestion = viewer.onAskQuestion,
                    save_callback = viewer.save_callback,
                    export_callback = viewer.export_callback,
                    tag_callback = viewer.tag_callback,
                    pin_callback = viewer.pin_callback,
                    star_callback = viewer.star_callback,
                    get_pin_state = viewer.get_pin_state,
                    get_star_state = viewer.get_star_state,
                    selection_data = viewer.selection_data,  -- Preserve for "Save to Note" feature
                    session_web_search_override = viewer.session_web_search_override,  -- Preserve session override
                }
                -- Set close_callback after creation so new_viewer is defined
                new_viewer.close_callback = function()
                    Active.release(new_viewer)
                end

                -- Set global reference to new viewer
                Active.show(new_viewer)
            end
        end

        -- Process the question with callback for streaming support
        -- IMPORTANT: Use viewer's cfg for the query, not the closure-captured temp_config
        -- This ensures expanded views use large_stream_dialog=true
        if history._pending_reply then return end
        history._pending_reply = true
        viewer._reply_pending = true
        local messages = {}
        for i, message in ipairs(history:getMessages()) do
            messages[i] = message
        end
        local nearby = cfg.features and (cfg.features._compose_nearby_text or cfg.features._original_context)
        local sent_question = question
        if viewer.include_reply_nearby and nearby and nearby ~= "" then
            sent_question = "Nearby text:\n" .. nearby .. "\n\n[User Question]\n" .. question
        end
        messages[#messages + 1] = {
            role = MessageHistory.ROLES.USER,
            content = sent_question,
        }
        transport.query(messages, request_config, function(success, answer, err, reasoning, web_search_used, partial, stopped)
            history._pending_reply = nil
            viewer._reply_pending = nil
            local active = Active.current()
            if active and active._message_history == history then
                active._reply_pending = nil
                viewer = active
            end
            if success and answer and answer ~= "" then
                if viewer.reply_draft == question then viewer.reply_draft = nil end
                local sources = sent_question ~= question and {{ kind = "nearby", text = nearby }} or nil
                history:addUserMessage(sent_question, false, sent_question ~= question and question or nil, sources)
                history:addAssistantMessage(answer, ConfigHelper:getModelInfo(request_config), reasoning, ConfigHelper:buildDebugInfo(request_config), web_search_used)

                -- Determine if auto-save should apply:
                -- auto_save_all_chats = always, OR auto_save_chats + chat already saved once
                local should_auto_save = cfg.features and (
                    cfg.features.auto_save_all_chats or
                    (cfg.features.auto_save_chats ~= false and cfg.features.chat_saved)
                )

                -- Clear expanded_from_skip BEFORE recreating viewer, so new viewer
                -- renders "Autosaved" (disabled) once auto-save will handle it
                if cfg.features and cfg.features.expanded_from_skip and should_auto_save then
                    cfg.features.expanded_from_skip = nil
                end

                updateViewer()

                -- Warn once if conversation context is getting large
                if history:getAssistantTurnCount() > 1
                    and not history._context_warning_shown then
                    local system_text = cfg.system and cfg.system.text or ""
                    local token_estimate = history:estimateTokens(system_text)
                    if token_estimate > 50000 then
                        history._context_warning_shown = true
                        local token_k = math.floor(token_estimate / 1000)
                        UIManager:show(InfoMessage:new{
                            text = T(_("This conversation is using approximately %1K tokens. Each follow-up resends the full history. Consider starting a new chat to reduce costs and maintain quality."), token_k),
                        })
                    end
                end

                if should_auto_save then autoSaveResponse(writer, cfg, document_path, history) end
            else
                viewer.reply_draft = viewer.reply_draft or question
                viewer:showReplyFailure(err, partial, stopped)
            end
        end, plugin and plugin.settings)

        -- For non-streaming, the callback was already called, viewer will be updated
    end
end
