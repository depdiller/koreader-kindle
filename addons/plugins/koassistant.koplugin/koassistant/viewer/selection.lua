local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local clearTextHighlight = require("koassistant_ui.request_view").clearHighlight

return function(ChatGPTViewer)
  function ChatGPTViewer:handleTextSelection(text, hold_duration, start_idx, end_idx, to_source_index_func)
    if self.text_selection_callback then
      self.text_selection_callback(text, hold_duration, start_idx, end_idx, to_source_index_func)
      return
    end

    -- Count words: 1 word → auto dictionary, 2+ → selection popup
    local word_count = 0
    if text then
      for _w in text:gmatch("%S+") do
        word_count = word_count + 1
        if word_count > 1 then break end  -- Early exit, only need to know if >1
      end
    end

    if word_count == 1 then
      -- Single word: auto dictionary lookup (fast path)
      local ui = self._ui or (self.configuration and self.configuration._rerun_ui)
      if ui and ui.dictionary then
        ui.dictionary:onLookupWord(text)
        self:clearTextHighlight()
        return
      end
    end

    -- 2+ words: show selection popup (all view modes)
    self:showTextSelectionPopup(text)
  end

  function ChatGPTViewer:showTextSelectionPopup(text)
    local ui = self._ui or (self.configuration and self.configuration._rerun_ui)
    local document_path = self.configuration and self.configuration.document_path
    local plugin = self._plugin
    local self_ref = self

    ChatGPTViewer.buildTextSelectionPopup(text, {
      ui = ui,
      plugin = plugin,
      document_path = document_path,
      configuration = self.configuration,
      append_to_notebook = function(selected_text)
        self_ref:appendSelectionToNotebook(selected_text)
      end,
      clear_highlight = function()
        self_ref:clearTextHighlight()
      end,
    })
  end

  ChatGPTViewer.clearTextHighlight = clearTextHighlight

  --- Shared text selection popup builder. Used by ChatGPTViewer and X-Ray browser.
  --- @param text string Selected text
  --- @param opts table Options: ui, plugin, document_path, configuration, append_to_notebook, clear_highlight
  function ChatGPTViewer.buildTextSelectionPopup(text, opts)
    local ui = opts.ui
    local plugin = opts.plugin
    local document_path = opts.document_path
    local clear_highlight = opts.clear_highlight

    local flat_buttons = {}
    local dialog_ref = {}

    local function close_and_clear()
      if dialog_ref.dialog then
        UIManager:close(dialog_ref.dialog)
      end
      if clear_highlight then clear_highlight() end
    end

    -- Copy
    table.insert(flat_buttons, {
      text = _("Copy"),
      callback = function()
        close_and_clear()
        if Device:hasClipboard() then
          Device.input.setClipboardText(text)
          UIManager:show(Notification:new{
            text = _("Copied to clipboard."),
          })
        end
      end,
    })

    -- Dictionary
    if ui and ui.dictionary then
      table.insert(flat_buttons, {
        text = _("Dictionary"),
        callback = function()
          close_and_clear()
          ui.dictionary:onLookupWord(text)
        end,
      })
    end

    -- Translate
    if plugin and ui then
      table.insert(flat_buttons, {
        text = _("Translate"),
        callback = function()
          close_and_clear()
          local Actions = require("prompts/actions")
          local Dialogs = require("koassistant_dialogs")
          local action = Actions.getById("translate")
          if action then
            Dialogs.executeDirectAction(ui, action, text, opts.configuration, plugin)
          end
        end,
      })
    end

    -- Add to Notebook (book chats only, when notebook path is valid)
    if opts.append_to_notebook and document_path
        and document_path ~= "__GENERAL_CHATS__"
        and document_path ~= "__MULTI_BOOK_CHATS__" then
      local Notebook = require("koassistant_notebook")
      if Notebook.getPath(document_path) then
        table.insert(flat_buttons, {
          text = _("Add to Notebook"),
          callback = function()
            close_and_clear()
            opts.append_to_notebook(text)
          end,
        })
      end
    end

    -- Arrange in 2-column grid
    local buttons = {}
    for i = 1, #flat_buttons, 2 do
      if flat_buttons[i + 1] then
        table.insert(buttons, { flat_buttons[i], flat_buttons[i + 1] })
      else
        table.insert(buttons, { flat_buttons[i] })
      end
    end

    dialog_ref.dialog = ButtonDialog:new{
      buttons = buttons,
      dismissable = true,
      tap_close_callback = clear_highlight,
    }
    UIManager:show(dialog_ref.dialog)
  end
end
