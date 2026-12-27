local Active = require("koassistant.viewer.active")
local ChatGPTViewer = require("koassistant_chatgptviewer")
local _ = require("koassistant_gettext")

return function(history, highlightedText)
    local recreate_func

    -- Recreate function for rotation handling
    -- Takes state captured by ChatGPTViewer:captureState() and recreates the viewer
    recreate_func = function(state, previous_viewer)
        if Active.current() ~= previous_viewer then return end

        local arrived_during_rotation = state.assistant_turn_count
            and history:getAssistantTurnCount() > state.assistant_turn_count
        local scroll_to_last_question = arrived_during_rotation
            and state.configuration.features and state.configuration.features.scroll_to_last_message == true
        if arrived_during_rotation then
            state.title = _("Chat")
            state.text = history:createResultText(highlightedText, state.configuration)
            state.reply_draft = previous_viewer.reply_draft
        end
        local failure = previous_viewer._request_failure or state.request_failure
        previous_viewer._request_failure = nil

        -- Create new viewer with captured state but new dimensions
        local new_viewer = ChatGPTViewer:new {
            title = state.title,
            text = state.text,
            configuration = state.configuration,
            scroll_to_last_question = scroll_to_last_question,
            scroll_to_bottom = arrived_during_rotation and not scroll_to_last_question,
            compact_view = state.compact_view,
            dictionary_view = state.dictionary_view,
            _vocabulary_entry = state._vocabulary_entry,
            _vocabulary_parent = state._vocabulary_parent,
            render_markdown = state.render_markdown,
            _display_override = state._display_override,
            show_debug_in_chat = state.show_debug_in_chat,
            -- Set BOTH property names for compatibility
            original_history = state.original_history,
            _message_history = state.original_history,
            original_highlighted_text = state.original_highlighted_text,
            hide_highlighted_text = state.hide_highlighted_text,
            reply_draft = state.reply_draft,
            reply_cursor = state.reply_cursor,
            include_reply_nearby = state.include_reply_nearby,
            session_web_search_override = state.session_web_search_override,
            selection_data = state.selection_data,  -- Preserve for "Save to Note" feature
            _plugin = state._plugin,  -- For text selection dictionary lookup
            _ui = state._ui,  -- For text selection dictionary lookup
            -- Callbacks from captured state
            onAskQuestion = state.onAskQuestion,
            save_callback = state.save_callback,
            export_callback = state.export_callback,
            tag_callback = state.tag_callback,
            pin_callback = state.pin_callback,
            star_callback = state.star_callback,
            get_pin_state = state.get_pin_state,
            get_star_state = state.get_star_state,
            settings_callback = state.settings_callback,
            update_debug_callback = state.update_debug_callback,
            -- Pass recreate function for subsequent rotations
            _recreate_func = recreate_func,
        }
        -- Set close_callback after creation so new_viewer is defined
        new_viewer.close_callback = function()
            Active.release(new_viewer)
        end

        Active.show(new_viewer)

        -- Restore scroll position
        if not arrived_during_rotation and state.scroll_ratio and state.scroll_ratio > 0 then
            new_viewer:restoreScrollPosition(state.scroll_ratio)
        end
        if failure then
            new_viewer:showRequestFailure(failure)
        elseif state.reply_open then
            new_viewer:restoreReply(state)
        elseif state.reopen_owned_window then
            state.reopen_owned_window(new_viewer)
        end
    end
    return recreate_func
end
