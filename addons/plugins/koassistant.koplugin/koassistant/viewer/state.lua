local ActionMenu = require("koassistant_ui.action_menu")

return function(ChatGPTViewer)
  -- Capture current viewer state for restoration after recreation
  function ChatGPTViewer:captureState()
    local bar = self.scroll_text_w and self.scroll_text_w.v_scroll_bar
    local scroll_ratio = bar and bar.low > 0 and (bar.low + bar.high) / 2 or 0
    local reply = self._reply_dialog
    local overlay = reply and reply._assistant_overlay
    local keyboard_visible = reply and reply:isKeyboardVisible()
    if overlay then keyboard_visible = overlay._assistant_keyboard_visible end
    local failure = self._visible_request_failure
    if failure and failure.partial then
      local low, high = self._request_failure_dialog.scroll_text_w.text_widget:getVisibleHeightRatios()
      failure.scroll_ratio = low > 0 and (high == 1 and 1 or (low + high) / 2) or nil
    end

    return {
      title = self.title,
      text = self.text,
      render_markdown = self.render_markdown,
      show_debug_in_chat = self.show_debug_in_chat,
      scroll_ratio = scroll_ratio,
      configuration = self.configuration,
      compact_view = self.compact_view,
      dictionary_view = self.dictionary_view,
      _vocabulary_entry = self._vocabulary_entry,
      _vocabulary_parent = self._vocabulary_parent,
      original_history = self.original_history,
      original_highlighted_text = self.original_highlighted_text,
      assistant_turn_count = self._message_history and self._message_history:getAssistantTurnCount(),
      hide_highlighted_text = self.hide_highlighted_text,
      reply_draft = reply and reply:getInputText() or self.reply_draft,
      reply_cursor = reply and reply._input_widget.charpos or self.reply_cursor,
      reply_open = reply ~= nil,
      reply_keyboard = keyboard_visible,
      reply_overlay = overlay,
      reopen_owned_window = ActionMenu.captureReopen(self._actions_menu),
      request_failure = failure,
      include_reply_nearby = self.include_reply_nearby,
      _display_override = self._display_override,
      session_web_search_override = self.session_web_search_override,
      selection_data = self.selection_data,  -- Preserve for "Save to Note" feature
      -- Plugin/UI references for text selection dictionary lookup
      _plugin = self._plugin,
      _ui = self._ui,
      -- Callbacks (will be re-bound by recreate function)
      onAskQuestion = self.onAskQuestion,
      save_callback = self.save_callback,
      export_callback = self.export_callback,
      tag_callback = self.tag_callback,
      pin_callback = self.pin_callback,
      star_callback = self.star_callback,
      get_pin_state = self.get_pin_state,
      get_star_state = self.get_star_state,
      close_callback = self.close_callback,
      settings_callback = self.settings_callback,
      update_debug_callback = self.update_debug_callback,
    }
  end

  function ChatGPTViewer:restoreReply(state)
    self._restore_reply_keyboard = state.reply_keyboard
    self:askAnotherQuestion()
    if state.reply_overlay and self._reply_dialog then
      state.reply_overlay._assistant_reopen(self._reply_dialog)
    end
  end

  -- Restore scroll position after recreation
  function ChatGPTViewer:restoreScrollPosition(scroll_ratio, refresh_mode)
    if self.scroll_text_w and scroll_ratio and scroll_ratio > 0 then
      -- The ratio identifies the middle of the visible content in both modes.
      self.scroll_text_w:scrollToRatio(scroll_ratio, false, refresh_mode)
    end
  end
end
