local BD = require("ui/bidi")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")

return function(ChatGPTViewer)
  function ChatGPTViewer:getSentBookTextTouchArea()
    local titlebar = self._titlebar
    local left, right = titlebar.left_button.dimen, titlebar.right_button.dimen
    if left.x > right.x then left, right = right, left end
    local x = left.x + left.w
    return Geom:new{ x = x, y = titlebar.dimen.y, w = right.x - x, h = titlebar:getHeight() }
  end

  function ChatGPTViewer:onTapClose(arg, ges_ev)
    if ges_ev.pos:notIntersectWith(self.frame.dimen) then
      self:onClose()
    elseif self._show_sent_book_text and ges_ev.pos:intersectWith(self:getSentBookTextTouchArea()) then
      self:showSentBookText()
    end
    return true
  end

  function ChatGPTViewer:onMultiSwipe(arg, ges_ev)
    -- For consistency with other fullscreen widgets where swipe south can't be
    -- used to close and where we then allow any multiswipe to close, allow any
    -- multiswipe to close this widget too.
    self:onClose()
    return true
  end

  function ChatGPTViewer:onClose()
    UIManager:close(self)
    if self.close_callback then
      self.close_callback()
    end
    return true
  end

  function ChatGPTViewer:onSwipe(arg, ges)
    if ges.pos:intersectWith(self.textw.dimen) then
      local direction = BD.flipDirectionIfMirroredUILayout(ges.direction)
      if direction == "west" then
        self.scroll_text_w:scrollText(1)
        return true
      elseif direction == "east" then
        self.scroll_text_w:scrollText(-1)
        return true
      else
        -- trigger a full-screen HQ flashing refresh
        UIManager:setDirty(nil, "full")
        -- a long diagonal swipe may also be used for taking a screenshot,
        -- so let it propagate
        return false
      end
    end
    -- Let our MovableContainer handle swipe outside of text
    return self.movable:onMovableSwipe(arg, ges)
  end

  -- The following handlers are similar to the ones in DictQuickLookup:
  -- we just forward to our MoveableContainer the events that our
  -- TextBoxWidget has not handled with text selection.
  function ChatGPTViewer:onHoldStartText(_, ges)
    -- Forward Hold events not processed by TextBoxWidget event handler
    -- to our MovableContainer
    return self.movable:onMovableHold(_, ges)
  end

  function ChatGPTViewer:onHoldPanText(arg, ges)
    -- Forward Hold events not processed by TextBoxWidget event handler
    -- to our MovableContainer
    -- We only forward it if we did forward the Touch
    if self.movable._touch_pre_pan_was_inside then
      return self.movable:onMovableHoldPan(arg, ges)
    end
  end

  function ChatGPTViewer:onHoldReleaseText(_, ges)
    -- Forward Hold events not processed by TextBoxWidget event handler
    -- to our MovableContainer
    return self.movable:onMovableHoldRelease(_, ges)
  end

  -- These 3 event processors are just used to forward these events
  -- to our MovableContainer, under certain conditions, to avoid
  -- unwanted moves of the window while we are selecting text in
  -- the definition widget.
  function ChatGPTViewer:onForwardingTouch(arg, ges)
    -- This Touch may be used as the Hold we don't get (for example,
    -- when we start our Hold on the bottom buttons)
    if not ges.pos:intersectWith(self.textw.dimen) then
      return self.movable:onMovableTouch(arg, ges)
    else
      -- Ensure this is unset, so we can use it to not forward HoldPan
      self.movable._touch_pre_pan_was_inside = false
    end
  end

  function ChatGPTViewer:onForwardingPan(arg, ges)
    -- We only forward it if we did forward the Touch or are currently moving
    if self.movable._touch_pre_pan_was_inside or self.movable._moving then
      return self.movable:onMovablePan(arg, ges)
    end
  end

  function ChatGPTViewer:onForwardingPanRelease(arg, ges)
    -- We can forward onMovablePanRelease() does enough checks
    return self.movable:onMovablePanRelease(arg, ges)
  end
end
