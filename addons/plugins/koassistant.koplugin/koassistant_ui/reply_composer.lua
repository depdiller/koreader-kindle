local ActionGrid = require("koassistant_ui.action_grid")
local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local UIConstants = require("koassistant_ui.constants")
local Blitbuffer = require("ffi/blitbuffer")

local Composer = {}

function Composer.focusedButtons(buttons, show_passage)
  local send
  for _, row in ipairs(buttons) do
    for _, button in ipairs(row) do
      if button.id == "send" then send = button end
    end
  end
  local height = ActionGrid.buttonHeight()
  assert(send, "KOAssistant Send button unavailable")
  send.id = "send"
  send.height = height
  send.font_bold = true
  send.is_enter_default = true
  return {{
    {
      text = _("Attached passage…"),
      id = "attached_passage",
      height = height,
      font_bold = false,
      callback = show_passage,
    },
    send,
  }}
end

function Composer.install(ChatGPTViewer)
  function ChatGPTViewer:showAttachedPassage(composer, can_apply)
    local features = self.configuration.features or {}
    local apply
    if can_apply then
      apply = function(enabled, dialog) dialog._assistant_reply_owner.include_reply_nearby = enabled end
    end
    return ChatGPTViewer.showRequestOptions(self.original_highlighted_text, features._compose_nearby_text
      or features._original_context, self.include_reply_nearby, {
        apply = apply, composer = composer, book = features.book_metadata,
        owner = not composer and self or nil,
        reopen = function(owner) return owner:showAttachedPassage() end,
      })
  end

  function ChatGPTViewer:askAnotherQuestion()
    if self._reply_pending or (self._message_history and self._message_history._pending_reply) then return end
    local input_dialog
    local selection = self.original_highlighted_text
    local buttons = {{
      {
        text = _("Cancel"),
        id = "close",
        height = ActionGrid.buttonHeight(),
        font_bold = false,
        callback = function() UIManager:close(input_dialog) end,
      },
      {
        text = _("Send"),
        id = "send",
        height = ActionGrid.buttonHeight(),
        is_enter_default = true,
        callback = function()
          local text = input_dialog:getInputText()
          if not self.onAskQuestion or self._reply_pending then return end
          if not text or not text:find("%S") then
            UIManager:show(InfoMessage:new{ text = _("Type a reply first."), timeout = 2 })
            return
          end
          self.reply_draft = text
          UIManager:close(input_dialog)
          self.onAskQuestion(self, text)
        end,
      },
    }}
    if selection and selection ~= "" then
      table.insert(buttons, 1, {{
        text = _("Attached passage…"),
        id = "attached_passage",
        height = ActionGrid.buttonHeight(),
        font_bold = false,
        callback = function() self:showAttachedPassage(input_dialog, true) end,
      }})
    end
    input_dialog = InputDialog:new {
      title = self.title == _("Explain") and _("Reply in Chat") or _("Reply"),
      input = self.reply_draft or "",
      input_hint = _("Type your reply..."),
      allow_newline = true,
      use_available_height = true,
      width = UIConstants.DIALOG_WIDTH(),
      buttons = buttons,
      view_pos_callback = function(top_line, charpos)
        if charpos then
          self.reply_cursor = charpos
        else
          return 1, self.reply_cursor
        end
      end,
      onCloseWidget = function(dialog)
        ChatGPTViewer.closeComposerOverlay(dialog)
        local draft = dialog:getInputText()
        self.reply_draft = draft ~= "" and draft or nil
        self._reply_dialog = nil
        InputDialog.onCloseWidget(dialog)
      end,
    }
    self._reply_dialog = input_dialog
    input_dialog._assistant_reply_owner = self
    input_dialog._input_widget._frame_textwidget.color = Blitbuffer.COLOR_GRAY
    UIManager:show(input_dialog)
    if self.reply_cursor then input_dialog._input_widget:moveCursorToCharPos(self.reply_cursor) end
    if self._restore_reply_keyboard ~= false then input_dialog:onShowKeyboard() end
    self._restore_reply_keyboard = nil
  end
end

return Composer
