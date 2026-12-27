local Active = require("koassistant.viewer.active")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

return function(ChatGPTViewer)
  function ChatGPTViewer:expandToFullView()
    -- Regenerate text from message history with prefixes (compact_view=false)
    -- This is needed because the original text was generated without prefixes
    local expanded_text = self.text
    local expanded_config = nil  -- Will hold config with compact_view=false
    if self.configuration then
      -- Create a config copy with compact_view=false to regenerate with prefixes
      expanded_config = {}
      for k, v in pairs(self.configuration) do
        if type(v) == "table" then
          expanded_config[k] = {}
          for k2, v2 in pairs(v) do
            expanded_config[k][k2] = v2
          end
        else
          expanded_config[k] = v
        end
      end
      -- Reset ALL compact-mode settings so expanded view works correctly
      if expanded_config.features then
        expanded_config.features.compact_view = false
        expanded_config.features.dictionary_view = false
        expanded_config.features.minimal_buttons = false
        expanded_config.features.translate_view = false
        expanded_config.features.simple_view = false
        expanded_config.features.translate_hide_quote = false
        expanded_config.features.hide_highlighted_text = false
        expanded_config.features._assistant_passage_preview = self.original_highlighted_text
          and self.original_highlighted_text ~= ""
        expanded_config.features.response_language = expanded_config.features.response_language
          or expanded_config.features.dictionary_language
        -- Reset streaming to use large dialog (user's default setting)
        -- This is critical for replies after expand to use the full streaming dialog
        expanded_config.features.large_stream_dialog = true
        -- Remove __SKIP__ storage_key so expanded chats become saveable
        -- Dictionary/translate chats with "Don't Save" can be saved after expanding
        if expanded_config.features.storage_key == "__SKIP__" then
          expanded_config.features.storage_key = nil
          -- Mark as expanded from skip so save button shows "Save" (not "Autosaved")
          -- until the user explicitly saves or a reply triggers auto-save
          expanded_config.features.expanded_from_skip = true
        end
        -- Enable debug display after expand (follows global setting)
        -- Compact view hides debug, but expanded view can show it
      end
      -- Regenerate text with prefixes
      if self._message_history then
        expanded_text = self._message_history:createResultText(self.original_highlighted_text, expanded_config)
      end
    end

    -- Collect current state
    -- Use expanded_config (with compact_view=false) so debug toggle and other features work correctly
    local config_for_full_view = expanded_config or self.configuration

    -- Get the message history - could be stored as _message_history or original_history
    local message_history = self._message_history or self.original_history

    local current_state = {
      text = expanded_text,  -- Use regenerated text with prefixes
      title = _("Chat"),
      title_multilines = self.title_multilines,
      title_shrink_font_to_fit = self.title_shrink_font_to_fit,
      _display_override = self._display_override,
      reply_draft = self.reply_draft,
      -- CRITICAL: Set BOTH property names for compatibility
      -- _message_history is used by expandToFullView for text regeneration
      -- original_history is used by toggleDebugDisplay, toggleHighlightVisibility, and other features
      _message_history = message_history,
      original_history = message_history,
      original_highlighted_text = self.original_highlighted_text,
      _vocabulary_entry = self._vocabulary_entry,
      _vocabulary_parent = self._vocabulary_parent,
      _ui = self._ui,
      _plugin = self._plugin,
      configuration = config_for_full_view,
      onAskQuestion = self.onAskQuestion,
      save_callback = self.save_callback,
      export_callback = self.export_callback,
      tag_callback = self.tag_callback,
      pin_callback = self.pin_callback,
      star_callback = self.star_callback,
      get_pin_state = self.get_pin_state,
      get_star_state = self.get_star_state,
      close_callback = self.close_callback,
      add_default_buttons = true,
      render_markdown = self.render_markdown,
      markdown_font_size = self.markdown_font_size,
      text_align = self.text_align,
      show_debug_in_chat = self.show_debug_in_chat,
      hide_highlighted_text = false,  -- Show highlighted text in full view
      _recreate_func = self._recreate_func,
      settings_callback = self.settings_callback,
      update_debug_callback = self.update_debug_callback,
      selection_data = self.selection_data,  -- Preserve for "Save to Note" feature
      -- Explicitly disable compact/dictionary modes
      compact_view = false,
      dictionary_view = false,
      minimal_buttons = false,
    }

    local full_viewer = ChatGPTViewer:new(current_state)
    -- Close and show in the same repaint so the book never appears between viewers.
    UIManager:close(self)
    Active.show(full_viewer)
  end

  function ChatGPTViewer:expandToDictionaryView()
    -- Expand compact view to full-size dictionary view (same buttons, bigger window)
    -- No text regeneration needed — both views hide prefixes
    local dict_config = nil
    if self.configuration then
      dict_config = {}
      for k, v in pairs(self.configuration) do
        if type(v) == "table" then
          dict_config[k] = {}
          for k2, v2 in pairs(v) do
            dict_config[k][k2] = v2
          end
        else
          dict_config[k] = v
        end
      end
      if dict_config.features then
        dict_config.features.compact_view = false
        dict_config.features.dictionary_view = true
        dict_config.features.minimal_buttons = true
        -- Full-size window uses large streaming dialog for re-runs
        dict_config.features.large_stream_dialog = true
      end
    end

    local config_for_dict_view = dict_config or self.configuration
    local message_history = self._message_history or self.original_history

    local current_state = {
      text = self.text,  -- Same text, no regeneration needed
      title = self.title,
      _display_override = self._display_override,
      title_multilines = self.title_multilines,
      title_shrink_font_to_fit = self.title_shrink_font_to_fit,
      _message_history = message_history,
      original_history = message_history,
      original_highlighted_text = self.original_highlighted_text,
      _ui = self._ui,
      _plugin = self._plugin,
      _vocabulary_entry = self._vocabulary_entry,
      _vocabulary_parent = self._vocabulary_parent,
      configuration = config_for_dict_view,
      onAskQuestion = self.onAskQuestion,
      save_callback = self.save_callback,
      export_callback = self.export_callback,
      tag_callback = self.tag_callback,
      pin_callback = self.pin_callback,
      star_callback = self.star_callback,
      get_pin_state = self.get_pin_state,
      get_star_state = self.get_star_state,
      close_callback = self.close_callback,
      add_default_buttons = true,
      render_markdown = self.render_markdown,
      markdown_font_size = self.markdown_font_size,
      text_align = self.text_align,
      show_debug_in_chat = self.show_debug_in_chat,
      hide_highlighted_text = self.hide_highlighted_text,
      _recreate_func = self._recreate_func,
      settings_callback = self.settings_callback,
      update_debug_callback = self.update_debug_callback,
      selection_data = self.selection_data,
      compact_view = false,
      dictionary_view = true,
      minimal_buttons = true,
    }

    local scroll_ratio = self:captureState().scroll_ratio
    local dict_viewer = ChatGPTViewer:new(current_state)
    UIManager:close(self)
    Active.show(dict_viewer)
    dict_viewer:restoreScrollPosition(scroll_ratio, "ui")
  end
end
