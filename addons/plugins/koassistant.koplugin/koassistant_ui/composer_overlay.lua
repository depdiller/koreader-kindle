local UIManager = require("ui/uimanager")

local function closeComposerOverlay(composer)
  local overlay = composer._assistant_overlay
  composer._assistant_overlay = nil
  if overlay then UIManager:close(overlay) end
end

local function setOverlayReopen(viewer, reopen)
  viewer._assistant_reopen = function(new_owner)
    local bar = viewer.scroll_text_w.v_scroll_bar
    local low, high = bar.low, bar.high
    local ratio = viewer._assistant_scroll_ratio
    if high - low < 1 then
      ratio = low == 0 and 0 or (high == 1 and 1 or (low + high) / 2)
    end
    local reopened = reopen(new_owner)
    if reopened and ratio then
      reopened._assistant_scroll_ratio = ratio
      reopened.scroll_text_w:scrollToRatio(ratio)
    end
  end
end

local function setComposerOverlay(viewer, composer, keyboard_visible, reopen)
  if not composer then return end
  composer._assistant_overlay = viewer
  setOverlayReopen(viewer, reopen)
  viewer._assistant_keyboard_visible = keyboard_visible
  local close_widget = viewer.onCloseWidget
  viewer.onCloseWidget = function(dialog)
    close_widget(dialog)
    if composer._assistant_overlay == dialog then
      composer._assistant_overlay = nil
      if keyboard_visible and UIManager:isWidgetShown(composer) then composer:onShowKeyboard() end
    end
  end
end


return { close = closeComposerOverlay, attach = setComposerOverlay, capture = setOverlayReopen }
