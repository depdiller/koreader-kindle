local ChatActions = require("koassistant_ui.chat_actions")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local _ = require("koassistant_gettext")
local ChatGPTViewer = require("koassistant_chatgptviewer")

local safeClose = require("koassistant.storage.browser.close")
local saveSetting = require("koassistant.storage.browser.viewer_settings")
local copy = require("koassistant.storage.browser.copy")

return function(self_ref, ui, document_path, chat, chat_history_manager, config, on_list_changed,
        history, saveContinuedChat, addMessage)
    -- Get stored highlighted text for display toggle (available for chats saved after this feature)
    local chat_highlighted_text = chat.original_highlighted_text or ""
    local date_str = os.date("%Y-%m-%d %H:%M", chat.timestamp or 0)
    local msg_count = #(chat.messages or {})
    local model = chat.model or "AI"
    -- Shorten model name for display
    local short_model = model:gsub("%-20%d%d%d%d%d%d$", "")

    -- Compact title: "Title • date • model • count"
    local detailed_title = (chat.title or _("Untitled")) .. " • " ..
                          date_str .. " • " ..
                          short_model .. " • " ..
                          tostring(msg_count)

    local function showLoadingDialog()
        local loading = InfoMessage:new{
            text = _("Loading..."),
            timeout = 0.1
        }
        UIManager:show(loading)
    end

    local function showChatViewer(content_text, state, session_web_search)
        -- Always close existing viewer first
        safeClose(self_ref.current_chat_viewer)
        self_ref.current_chat_viewer = nil

        -- Note: launch context is now included in createResultText() via history.launch_context
        local display_text = content_text or (state and state.text) or history:createResultText(chat_highlighted_text, config)

        local scroll_setting_enabled = config and config.features and config.features.scroll_to_last_message == true
        -- Only scroll to last question if there are multiple responses (not for single-turn chats)
        local has_multiple_turns = history and history.getAssistantTurnCount and history:getAssistantTurnCount() > 1
        local viewer = ChatGPTViewer:new{
            title = detailed_title,
            text = display_text,
            -- Show last exchange on initial open if setting enabled AND there are multiple turns
            scroll_to_last_question = state == nil and scroll_setting_enabled and has_multiple_turns,
            scroll_to_bottom = state == nil and not (scroll_setting_enabled and has_multiple_turns),
            configuration = config,
            original_history = history,
            original_highlighted_text = chat_highlighted_text,
            session_web_search_override = session_web_search,  -- Preserve session override
            reply_draft = state and state.reply_draft,
            reply_cursor = state and state.reply_cursor,
            include_reply_nearby = state and state.include_reply_nearby,
            _plugin = ui and ui.koassistant,  -- For text selection dictionary lookup
            _ui = ui,  -- For text selection dictionary lookup
            settings_callback = function(path, value)
                saveSetting(ui, config, path, value)
            end,
            update_debug_callback = function(show_debug)
                if history and history.show_debug_in_chat ~= nil then
                    history.show_debug_in_chat = show_debug
                end
            end,
            onAskQuestion = function(self_viewer, question)
                -- Store session web search override before viewer is closed
                local viewer_web_search = self_viewer.session_web_search_override

                -- Apply session web search override if set on the viewer
                if viewer_web_search ~= nil then
                    config.enable_web_search = viewer_web_search
                end

                showLoadingDialog()

                UIManager:nextTick(function()
                    -- Use callback pattern for streaming support
                    local function onResponseComplete(success, answer, err)
                        if success and answer then
                            local new_content = history:createResultText(chat_highlighted_text, config)
                            showChatViewer(new_content, nil, viewer_web_search)
                        else
                            UIManager:show(InfoMessage:new{
                                text = _("Failed to get response: ") .. (err or "Unknown error"),
                                timeout = 2,
                            })
                        end
                    end

                    local answer = addMessage(question, false, onResponseComplete)

                    -- For non-streaming, the answer is returned directly and callback was already called
                    -- For streaming, answer is nil and callback will be called when stream completes
                end)
            end,
            save_callback = function()
                if config.features.auto_save_all_chats then
                    UIManager:show(InfoMessage:new{
                        text = _("Auto-save is enabled in settings"),
                        timeout = 2,
                    })
                elseif config.features.auto_save_chats ~= false then
                    UIManager:show(InfoMessage:new{
                        text = _("Continued chats are automatically saved"),
                        timeout = 2,
                    })
                else
                    UIManager:show(InfoMessage:new{
                        text = saveContinuedChat() and _("Chat saved") or _("Failed to save chat"),
                        timeout = 2,
                    })
                end
            end,
            export_callback = function()
                copy(chat_history_manager, document_path, chat, config)
            end,
            tag_callback = function(owner)
                ChatActions.showTags(owner, document_path, chat.id, chat_history_manager)
            end,
            get_pin_state = function() return ChatActions.getPinState(document_path, history) end,
            get_star_state = function()
                return ChatActions.getStarState(document_path, history.chat_id, chat_history_manager)
            end,
            pin_callback = function(owner)
                ChatActions.togglePin(owner, document_path, history, { title = chat.book_title, author = chat.book_author })
            end,
            star_callback = function()
                ChatActions.toggleStar(document_path, history.chat_id, chat_history_manager)
            end,
            close_callback = function()
                self_ref.current_chat_viewer = nil
                -- Refresh parent chat list (updates star prefix, message counts, etc.)
                if on_list_changed then
                    on_list_changed()
                end
            end,
            -- Add rotation support by providing a recreation function
            _recreate_func = function(captured_state)
                -- Simply recreate by calling showChatViewer with state
                -- This preserves all the same callbacks and settings through closure
                showChatViewer(nil, captured_state)
            end,
            -- Restore scroll position if provided (from rotation)
            _initial_scroll_ratio = state and state.scroll_ratio or nil,
        }

        self_ref.current_chat_viewer = viewer
        UIManager:show(viewer)
        if state and state.reply_open then
            viewer:restoreReply(state)
        elseif state and state.reopen_owned_window then
            state.reopen_owned_window(viewer)
        end
    end

    showChatViewer()
end
