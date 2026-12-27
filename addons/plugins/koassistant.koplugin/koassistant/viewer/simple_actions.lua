local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local InputDialog = require("ui/widget/inputdialog")
local Notification = require("ui/widget/notification")
local Screen = require("device").screen
local T = require("ffi/util").template
local UIConstants = require("koassistant_ui.constants")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

return function(self)
    -- Build second row based on whether callbacks are provided
    local simple_view_row2 = {}

    -- → Chat button: launch a new chat about this artifact
    if self.on_launch_chat then
      table.insert(simple_view_row2, {
        text = _("→ Chat"),
        id = "launch_chat",
        callback = function()
          local artifact_viewer = self
          local chat_input
          chat_input = InputDialog:new{
            title = _("Chat about this artifact"),
            input = "",
            input_type = "text",
            input_hint = _("What would you like to discuss?"),
            input_height = 8,
            allow_newline = true,
            input_multiline = true,
            text_height = 380,
            width = UIConstants.DIALOG_WIDTH(),
            text_widget_width = UIConstants.DIALOG_WIDTH() - Screen:scaleBySize(50),
            text_widget_height = math.floor(Screen:getHeight() * 0.38),
            buttons = {{
              {
                text = _("Cancel"),
                id = "close",
                font_bold = false,
                callback = function()
                  UIManager:close(chat_input)
                end,
              },
              {
                text = _("Send"),
                is_enter_default = true,
                font_bold = false,
                callback = function()
                  local input_text = chat_input:getInputText()
                  UIManager:close(chat_input)
                  if input_text and input_text ~= "" then
                    local launch_fn = artifact_viewer.on_launch_chat
                    artifact_viewer:onClose()
                    UIManager:scheduleIn(0.1, function()
                      launch_fn(input_text)
                    end)
                  end
                end,
              },
            }},
          }
          -- Non-bold title
          chat_input.title_bar.title_face = Font:getFace("smallinfofont")
          chat_input.title_bar:init()
          -- Lighter input field border
          chat_input._input_widget._frame_textwidget.color = Blitbuffer.COLOR_GRAY
          UIManager:show(chat_input)
          chat_input:onShowKeyboard()
        end,
        hold_callback = function()
          UIManager:show(Notification:new{
            text = _("Start a new chat about this artifact"),
            timeout = 2,
          })
        end,
      })
    end

    -- MD/TXT toggle
    table.insert(simple_view_row2, {
      text_func = function()
        return self.render_markdown and "MD ON" or "TXT ON"
      end,
      id = "toggle_markdown",
      callback = function()
        self:toggleMarkdown()
      end,
      hold_callback = self.default_hold_callback,
    })
    -- Info button (shows metadata popup) - in Row 2 for balanced button distribution
    if self._info_text then
      table.insert(simple_view_row2, {
        text = _("Info"),
        id = "info_cache",
        callback = function()
          local InfoMessage = require("ui/widget/infomessage")
          UIManager:show(InfoMessage:new{
            text = self._info_text,
          })
        end,
        hold_callback = self.default_hold_callback,
      })
    end
    if self.on_open_reader and self.on_edit then
      -- Notebook mode: Open in Reader + Edit buttons
      table.insert(simple_view_row2, {
        text = _("Open in Reader"),
        id = "open_reader",
        callback = function()
          self:onClose()
          self.on_open_reader()
        end,
        hold_callback = self.default_hold_callback,
      })
      table.insert(simple_view_row2, {
        text = _("Edit"),
        id = "edit_notebook",
        callback = function()
          self:onClose()
          self.on_edit()
        end,
        hold_callback = self.default_hold_callback,
      })
    else
      -- Cache mode: Regenerate and/or Open Doc button
      if self.on_regenerate then
        local regen_label = self.regenerate_label or _("Regenerate")
        table.insert(simple_view_row2, {
          text = regen_label,
          id = "regenerate_cache",
          callback = function()
            local ConfirmBox = require("ui/widget/confirmbox")
            UIManager:show(ConfirmBox:new{
              text = T(_("Regenerate this %1?\n\nThe current %1 will be replaced."), self.cache_type_name or _("summary")),
              ok_text = regen_label,
              ok_callback = function()
                self:onClose()
                self.on_regenerate()
              end,
            })
          end,
          hold_callback = self.default_hold_callback,
        })
      end
      if not self._book_open and self._artifact_file then
        -- Book not open: show Open Doc button (alongside Regenerate if eligible)
        table.insert(simple_view_row2, {
          text = _("Open Doc"),
          id = "open_book",
          callback = function()
            self:onClose()
            local ReaderUI = require("apps/reader/readerui")
            ReaderUI:showReader(self._artifact_file)
          end,
          hold_callback = self.default_hold_callback,
        })
      end
      if self.on_delete then
        table.insert(simple_view_row2, {
          text = _("Delete"),
          id = "delete_cache",
          callback = function()
            local ConfirmBox = require("ui/widget/confirmbox")
            UIManager:show(ConfirmBox:new{
              text = T(_("Delete this %1?"), self.cache_type_name or _("summary")),
              ok_text = _("Delete"),
              ok_callback = function()
                self:onClose()
                self.on_delete()
              end,
            })
          end,
          hold_callback = self.default_hold_callback,
        })
      end
    end
    table.insert(simple_view_row2, {
      text = _("Close"),
      callback = function()
        self:onClose()
      end,
      hold_callback = self.default_hold_callback,
    })
    return simple_view_row2
end
