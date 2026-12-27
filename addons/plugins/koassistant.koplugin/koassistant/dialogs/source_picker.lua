return function(action, action_id, configuration, plugin, runAction)
    local is_highlight = action.context == "highlight" or action.context == "both"
    plugin:_showUnifiedActionPopup(action, action_id, {
        for_highlight = is_highlight or nil,
        on_execute = function(popup_state)
            configuration.features = configuration.features or {}
            configuration.features._source_mode = popup_state.source
            -- Highlight actions: set _highlight_section_scope for text extraction range
            if is_highlight and popup_state.scope == "section" and popup_state.section_entry then
                configuration.features._highlight_section_scope = {
                    start_page = popup_state.section_entry.start_page,
                    end_page = popup_state.section_entry.end_page,
                }
            end
            runAction()
        end,
    })
end
