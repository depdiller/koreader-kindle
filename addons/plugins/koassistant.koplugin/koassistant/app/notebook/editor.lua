local _ = require("koassistant_gettext")
local ActionMenu = require("koassistant_ui.action_menu")
local T = require("ffi/util").template
local util = require("util")
local showNotebookWindow = require("koassistant.app.notebook.window")

return function(AskGPT)
  --- Open notebook in TextEditor (edit mode)
  --- @param notebook_path string Full path to the notebook file
  --- @param document_path string The original document file path (for index updates)
  --- @param owner table|nil ChatGPTViewer that opened the notebook
  function AskGPT:openNotebookEditor(notebook_path, document_path, owner, draft)
    local InputDialog = require("ui/widget/inputdialog")
    local self_ref = self

    local content = util.readFromFile(notebook_path, "rb") or ""
    local filename = notebook_path:match("([^/]+)$") or "notebook.md"

    local editor = InputDialog:new{
      title = filename,
      input = draft and draft.text or content,
      fullscreen = true,
      condensed = true,
      allow_newline = true,
      cursor_at_end = false,
      add_nav_bar = true,
      keyboard_visible = draft and draft.keyboard or false,
      _charpos = draft and draft.cursor,
      _top_line_num = draft and draft.top_line,
      _text_modified = draft and draft.edited or false,
      _addSaveCloseButtons = owner and function(dialog)
        InputDialog._addSaveCloseButtons(dialog)
        ActionMenu.trackInputConfirmation(dialog)
      end,
      scroll_by_pan = true,

      save_callback = function(edited_content, _closing)
        local ok, err = util.writeToFile(edited_content, notebook_path)
        if ok then
          self_ref:updateNotebookIndex(document_path, "update")
          return true, _("Notebook saved")
        else
          return false, T(_("Failed to save: %1"), err or "unknown")
        end
      end,

      reset_callback = function(_content)
        return util.readFromFile(notebook_path, "rb") or "", _("Reset to last saved")
      end,
    }

    if owner then
      ActionMenu.keepInputState(editor, function(new_owner, state)
        self_ref:openNotebookEditor(notebook_path, document_path, new_owner, state)
      end)
    end
    showNotebookWindow(owner, editor)
    if draft and draft.keyboard then editor:onShowKeyboard() end
    if draft and draft.confirming_close then editor:onCloseDialog() end
  end
end
