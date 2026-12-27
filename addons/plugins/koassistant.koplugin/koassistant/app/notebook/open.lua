local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local T = require("ffi/util").template
local showNotebookWindow = require("koassistant.app.notebook.window")

return function(AskGPT)
  --- Open notebook for viewing or editing
  --- @param file_path string The document file path
  --- @param edit_mode boolean|nil If true, open in TextEditor (edit mode); otherwise open in reader (view mode)
  --- @param owner table|nil ChatGPTViewer that opened the notebook
  function AskGPT:openNotebookForFile(file_path, edit_mode, owner)
    local Notebook = require("koassistant_notebook")
    local notebook_path = Notebook.getPath(file_path)

    if not notebook_path then
      UIManager:show(InfoMessage:new{
        text = Notebook.getPathError(file_path),
        timeout = 4,
      })
      return
    end

    if not Notebook.exists(file_path) then
      -- Offer to create empty notebook
      local ConfirmBox = require("ui/widget/confirmbox")
      showNotebookWindow(owner, ConfirmBox:new{
        text = _("No notebook exists for this document. Create one?"),
        ok_callback = function()
          -- Create empty notebook with header
          local ok, err = Notebook.create(file_path)
          if ok then
            self:updateNotebookIndex(file_path, "update")
            -- Re-resolve path (vault mode may have generated collision-safe name)
            local created_path = Notebook.getPath(file_path)
            -- Open in edit mode for new notebooks
            self:openNotebookEditor(created_path, file_path, owner)
          else
            UIManager:show(InfoMessage:new{
              text = T(_("Failed to create notebook: %1"), err or "unknown"),
              timeout = 3,
            })
          end
        end,
      })
      return
    end

    if edit_mode then
      self:openNotebookEditor(notebook_path, file_path, owner)
    else
      self:openNotebookViewer(notebook_path, file_path, owner)
    end
  end

  --- Open notebook in viewer (mode determined by settings)
  --- @param notebook_path string Full path to the notebook file
  --- @param document_path string The original document file path (for callbacks)
  --- @param owner table|nil ChatGPTViewer that opened the notebook
  function AskGPT:openNotebookViewer(notebook_path, document_path, owner)
    local features = self.settings:readSetting("features") or {}
    local viewer_mode = features.notebook_viewer or "chatviewer"

    if viewer_mode == "reader" then
      local ReaderUI = require("apps/reader/readerui")
      ReaderUI:showReader(notebook_path)
    else
      self:openNotebookInChatViewer(notebook_path, document_path, owner)
    end
  end
end
