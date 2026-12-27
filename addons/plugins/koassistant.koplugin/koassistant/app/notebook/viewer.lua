local _ = require("koassistant_gettext")
local ActionMenu = require("koassistant_ui.action_menu")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local DataStorage = require("datastorage")
local T = require("ffi/util").template
local util = require("util")
local showNotebookWindow = require("koassistant.app.notebook.window")

return function(AskGPT)
  local function export(viewer, features, notebook_path)
    -- Default export path from settings
    local default_path
    local dir_option = features.export_save_directory or "exports_folder"
    if dir_option == "custom" and features.export_custom_path and features.export_custom_path ~= "" then
      default_path = features.export_custom_path
    elseif dir_option == "exports_folder" or dir_option == "ask" then
      default_path = DataStorage:getDataDir() .. "/koassistant_exports"
    else
      default_path = DataStorage:getDataDir()
    end

    ActionMenu.showPathChooser(viewer, {
      title = _("Select export folder"),
      path = default_path,
      show_hidden = false,
      onConfirm = function(selected_path)
        local filename = notebook_path:match("([^/]+)$") or "notebook.md"
        local filepath = selected_path .. "/" .. filename

        local input_file = io.open(notebook_path, "rb")
        if not input_file then
          UIManager:show(InfoMessage:new{
            text = _("Failed to read notebook file."),
          })
          return
        end
        local file_content = input_file:read("*all")
        input_file:close()

        local ok, err = util.writeToFile(file_content, filepath)
        if ok then
          UIManager:show(Notification:new{
            text = T(_("Saved to %1"), filename),
            timeout = 3,
          })
        else
          UIManager:show(InfoMessage:new{
            text = T(_("Export failed: %1"), err or "unknown error"),
          })
        end
      end,
    })
  end


  --- Open notebook in ChatGPTViewer simple_view mode
  --- @param notebook_path string Full path to the notebook file
  --- @param document_path string The original document file path (for edit callback)
  --- @param owner table|nil ChatGPTViewer that opened the notebook
  function AskGPT:openNotebookInChatViewer(notebook_path, document_path, owner, state)
    local ChatGPTViewer = require("koassistant_chatgptviewer")
    local Notebook = require("koassistant_notebook")

    local content = Notebook.read(document_path)
    if not content or content == "" then
      UIManager:show(InfoMessage:new{
        text = _("Notebook is empty"),
        timeout = 2,
      })
      return
    end

    -- Build title from document filename
    local book_name = document_path:match("([^/]+)%.[^%.]+$") or document_path:match("([^/]+)$") or ""
    local title = _("Notebook") .. " - " .. book_name

    local features = self.settings:readSetting("features") or {}
    local viewer_config = { features = features }

    local self_ref = self

    local on_edit = function()
      self_ref:openNotebookEditor(notebook_path, document_path, owner)
    end

    local on_open_reader = function()
      local ReaderUI = require("apps/reader/readerui")
      ReaderUI:showReader(notebook_path)
    end

    local viewer
    local on_export = function()
      export(viewer, features, notebook_path)
    end

    viewer = ChatGPTViewer:new{
      title = title,
      text = content,
      simple_view = true,
      render_markdown = state and state.render_markdown,
      configuration = viewer_config,
      on_edit = on_edit,
      on_open_reader = on_open_reader,
      on_export = on_export,
      _plugin = self_ref,
      _ui = self_ref.ui,
    }

    if owner then
      function viewer:_assistant_capture_reopen()
        local notebook_state = self:captureState()
        local view_state = { scroll_ratio = notebook_state.scroll_ratio, render_markdown = self.render_markdown }
        return function(new_owner)
          self_ref:openNotebookInChatViewer(notebook_path, document_path, new_owner, view_state)
        end
      end
    end
    showNotebookWindow(owner, viewer)
    if state and state.scroll_ratio > 0 then viewer:restoreScrollPosition(state.scroll_ratio) end
  end
end
