local UIManager = require("ui/uimanager")

return function(ChatGPTViewer)
  -- A queued task may have already been taken off the scheduler by the time
  -- the viewer is closed, rebuilt or given a newer answer.
  function ChatGPTViewer:_scheduleScroll(to_question)
    self:_cancelPendingScroll()
    local widget = self.scroll_text_w
    if not widget then return end
    local function scroll()
      if self._pending_scroll ~= scroll then return end
      self._pending_scroll = nil
      if widget ~= self.scroll_text_w or not UIManager:isWidgetShown(self) then return end
      if to_question then
        local ratio = self:calculateLastQuestionRatio()
        if widget.scrollToRatio then
          widget:scrollToRatio(ratio)
        elseif widget.scrollToBottom and ratio >= 0.9 then
          widget:scrollToBottom()
        end
      elseif self.render_markdown then
        widget:scrollToRatio(1)
      elseif widget.scrollToBottom then
        widget:scrollToBottom()
      end
    end
    self._pending_scroll = scroll
    UIManager:scheduleIn(0.1, scroll)
  end

  -- Calculate scroll ratio to show the last user question at top of viewport
  -- For plain text: uses character position for accuracy
  -- For markdown: uses line-based calculation (character positions don't match rendered content)
  function ChatGPTViewer:calculateLastQuestionRatio()
    if not self.text then return 0 end

    -- Find all "▶ User:" markers in the display text
    local user_marker = "▶ User:"
    local last_pos = nil
    local search_start = 1

    while true do
      local pos = self.text:find(user_marker, search_start, true)  -- plain text search
      if pos then
        last_pos = pos
        search_start = pos + 1
      else
        break
      end
    end

    -- If no user marker found or at the start, no scrolling needed
    if not last_pos or last_pos <= 1 then return 0 end

    -- For markdown mode, use line-based calculation
    -- Character positions don't match rendered positions (tables, formatting expand)
    if self.render_markdown then
      -- Count total lines and lines before last user marker
      local lines_before = 0
      local total_lines = 0
      local pos = 1
      while pos <= #self.text do
        local nl = self.text:find("\n", pos, true)
        if nl then
          total_lines = total_lines + 1
          if nl < last_pos then
            lines_before = lines_before + 1
          end
          pos = nl + 1
        else
          total_lines = total_lines + 1
          break
        end
      end

      if total_lines <= 1 then return 0 end
      local ratio = lines_before / total_lines
      return math.max(0, math.min(ratio, 1))
    else
      -- For plain text, character position is accurate
      local total_len = #self.text
      local ratio = (last_pos - 1) / total_len
      return math.max(0, math.min(ratio, 1))
    end
  end

  function ChatGPTViewer:onShow()
    local parent = self._vocabulary_parent
    local ownership = package.loaded.kindle_dialog_ownership
    if ownership and getmetatable(parent) == ChatGPTViewer and UIManager:isWidgetShown(parent) then
      ownership.track(parent, self)
    end
    UIManager:setDirty(self, function()
      return "ui", self.frame.dimen
    end)

    if self.scroll_to_last_question or self.scroll_to_bottom then
      self:_scheduleScroll(self.scroll_to_last_question)
    end

    return true
  end
end
