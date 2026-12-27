local _ = require("koassistant_gettext")
local Device = require("device")
local UIConstants = require("koassistant_ui.constants")
local TextViewer = require("ui/widget/textviewer")
local Size = require("ui/size")
local ActionGrid = require("koassistant_ui.action_grid")
local UIManager = require("ui/uimanager")

local Overlay = require("koassistant_ui.composer_overlay")

return function(ChatGPTViewer, showChoiceDialog)
  local function watchRotation(viewer, partial, options)
    local height = viewer.height
    local function reflow()
      if not UIManager:isWidgetShown(viewer) then return end
      if viewer.width == UIConstants.CHAT_WIDTH() and height == UIConstants.CHAT_HEIGHT() then return end
      local low, high = viewer.scroll_text_w.text_widget:getVisibleHeightRatios()
      options.scroll_ratio = low > 0 and (high == 1 and 1 or (low + high) / 2) or nil
      viewer:onClose()
      ChatGPTViewer.showPartialResponse(partial, options)
    end
    local function scheduleReflow()
      UIManager:unschedule(reflow)
      UIManager:nextTick(reflow)
    end
    viewer.onSetRotationMode = scheduleReflow
    viewer.onScreenResize = scheduleReflow
  end

  function ChatGPTViewer.showPartialResponse(partial, options)
    local composer = options.composer
    local keyboard_visible = composer and composer:isKeyboardVisible()
    if keyboard_visible then composer:onCloseKeyboard() end
    local viewer
    local buttons = {}
    if options.edit or composer then
      buttons[#buttons + 1] = {
        text = _("Edit question"),
        id = "edit_question",
        callback = function()
          viewer:onClose()
          if options.edit then options.edit() end
        end,
      }
    end
    buttons[#buttons + 1] = {
      text = _("Copy partial"),
      id = "copy_partial",
      callback = function() Device.input.setClipboardText(partial) end,
    }
    if options.retry then
      buttons[#buttons + 1] = {
        text = _("Retry"),
        id = "retry",
        callback = function()
          viewer:onClose()
          options.retry()
        end,
      }
    end
    local reason = not options.stopped and options.err
    local width = UIConstants.CHAT_WIDTH()
    viewer = TextViewer:new{
      title = options.stopped and _("Stopped · partial answer") or _("Failed · partial answer"),
      show_menu = false,
      text = reason and reason .. "\n\n" .. partial or partial,
      width = width,
      height = UIConstants.CHAT_HEIGHT(),
      buttons_table = ActionGrid.layout(buttons, width - 2 * Size.margin.default),
    }
    Overlay.attach(viewer, composer, keyboard_visible, function(new_composer)
      return ChatGPTViewer.showPartialResponse(partial, {
        composer = new_composer, edit = options.edit, retry = options.retry,
        err = options.err, stopped = options.stopped,
      })
    end)
    UIManager:show(viewer)
    if options.scroll_ratio then viewer.scroll_text_w:scrollToRatio(options.scroll_ratio) end
    if not composer and not options.owner then watchRotation(viewer, partial, options) end
    return viewer
  end

  function ChatGPTViewer:showRequestFailure(failure)
    if self._recreating and _G.ActiveChatViewer == self then
      self._request_failure = failure
      return
    end
    if not UIManager:isWidgetShown(self) then return end
    if self._request_failure_dialog then UIManager:close(self._request_failure_dialog) end
    local function retry()
      if failure.retry then
        failure.retry(self)
      else
        self.onAskQuestion(self, self.reply_draft)
      end
    end
    local dialog
    local edit = not failure.retry and function() self:askAnotherQuestion() end or nil
    if failure.partial then
      dialog = ChatGPTViewer.showPartialResponse(failure.partial, {
        retry = retry, edit = edit, owner = self, stopped = failure.stopped, err = failure.err,
        scroll_ratio = failure.scroll_ratio,
      })
    elseif failure.retry then
      local ConfirmBox = require("ui/widget/confirmbox")
      dialog = ConfirmBox:new{
        text = failure.stopped and _("Regeneration stopped.") or _("Could not regenerate the answer.") .. "\n" .. failure.err,
        ok_text = _("Retry"),
        cancel_text = _("Keep answer"),
        ok_callback = retry,
      }
      UIManager:show(dialog)
    else
      dialog = showChoiceDialog(_("Failed to get response") .. "\n" .. (failure.err or _("Unknown error")), {
        { text = _("Edit question…"), callback = edit },
        { text = _("Retry"), callback = retry },
      }, self.width - 2 * Size.margin.default)
    end

    self._request_failure_dialog = dialog
    self._visible_request_failure = failure
    local onCloseWidget = dialog.onCloseWidget
    dialog.onCloseWidget = function(closed)
      if self._request_failure_dialog == closed then
        self._request_failure_dialog = nil
        self._visible_request_failure = nil
      end
      onCloseWidget(closed)
    end
  end

  function ChatGPTViewer:showReplyFailure(err, partial, stopped)
    self:showRequestFailure{ err = err, partial = partial, stopped = stopped }
  end
end
