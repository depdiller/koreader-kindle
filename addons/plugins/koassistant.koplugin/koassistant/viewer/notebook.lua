local ActionGrid = require("koassistant_ui.action_grid")
local ActionMenu = require("koassistant_ui.action_menu")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

return function(ChatGPTViewer)
  function ChatGPTViewer:appendSelectionToNotebook(text)
    local Notebook = require("koassistant_notebook")
    local document_path = self.configuration and self.configuration.document_path
    local notebook_path = Notebook.getPath(document_path)

    if not notebook_path then
      UIManager:show(InfoMessage:new{
        text = Notebook.getPathError(document_path),
        timeout = 4,
      })
      return
    end

    -- Auto-create notebook if needed
    if not Notebook.exists(document_path) then
      local ok, err = Notebook.create(document_path)
      if not ok then
        UIManager:show(Notification:new{
          text = _("Failed to create notebook: ") .. (err or ""),
          timeout = 3,
        })
        return
      end
      -- Re-resolve path after creation (vault mode may generate filename)
      notebook_path = Notebook.getPath(document_path)
      if not notebook_path then return end
    end

    local file = io.open(notebook_path, "a")
    if not file then
      UIManager:show(Notification:new{
        text = _("Failed to open notebook"),
        timeout = 3,
      })
      return
    end

    local date_str = os.date("%Y-%m-%d %H:%M")
    file:write("\n---\n\n*Note (" .. date_str .. "):*\n\n" .. text .. "\n")
    file:close()

    -- Update index
    local stats = Notebook.getStats(document_path)
    if stats then
      local index = G_reader_settings:readSetting("koassistant_notebook_index", {})
      index[document_path] = stats
      G_reader_settings:saveSetting("koassistant_notebook_index", index)
      G_reader_settings:flush()
    end

    UIManager:show(Notification:new{
      text = _("Added to notebook"),
      timeout = 2,
    })
  end

  function ChatGPTViewer:getNotebookAction()
    local Notebook = require("koassistant_notebook")
    local path = self.configuration and self.configuration.document_path
    local enabled = Notebook.getPath(path) ~= nil
    local expands = enabled and self._plugin and Notebook.exists(path)
    return {
      id = "save_to_notebook",
      text = expands and _("Notebook…") or _("Add to Notebook"),
      enabled = enabled,
      opens_submenu = expands == true,
      callback = function(anchor, parent) self:showNotebookPopup(anchor, parent) end,
    }
  end

  function ChatGPTViewer:showNotebookPopup(anchor, parent)
    local Notebook = require("koassistant_notebook")
    local document_path = self.configuration and self.configuration.document_path
    if not Notebook.getPath(document_path) then
      UIManager:show(InfoMessage:new{
        text = Notebook.getPathError(document_path),
        timeout = 4,
      })
      return
    end

    local buttons = {{
      id = "append_chat",
      text = _("Add Chat to Notebook"),
      callback = function() self:saveToNotebook() end,
    }}
    if self._plugin and Notebook.exists(document_path) then
      buttons[#buttons + 1] = {
        id = "view_notebook",
        text = _("View Notebook"),
        callback = function() self._plugin:openNotebookForFile(document_path, false, self) end,
      }
      buttons[#buttons + 1] = {
        id = "edit_notebook",
        text = _("Edit Notebook"),
        callback = function() self._plugin:openNotebookForFile(document_path, true, self) end,
      }
    end
    local action = ActionGrid.actionOrMenu(buttons, {
      callback = function() self:showShortMenu(anchor, _("Notebook"), buttons, false, parent) end,
    })
    if #buttons == 1 then ActionMenu.close(self) end
    action.callback()
  end

  function ChatGPTViewer:saveToNotebook()
    -- Save chat to per-book notebook file
    local Notebook = require("koassistant_notebook")
    local document_path = self.configuration and self.configuration.document_path

    -- Centralized path check (handles general/multi-book, custom-without-path, etc.)
    if not Notebook.getPath(document_path) then
      UIManager:show(InfoMessage:new{
        text = Notebook.getPathError(document_path),
        timeout = 4,
      })
      return
    end

    local history = self._message_history or self.original_history
    if not history then
      UIManager:show(Notification:new{
        text = _("No response to save"),
        timeout = 2,
      })
      return
    end

    -- Get ReaderUI for page info
    local ReaderUI = require("apps/reader/readerui")
    local reader_ui = ReaderUI.instance

    -- Get content format setting (default: qa)
    local features = self.configuration and self.configuration.features or {}
    local content_format = features.notebook_content_format or "qa"

    -- Save to notebook
    local model_name = self.configuration and self.configuration.model
    local ok, err = Notebook.saveChat(document_path, history, self.original_highlighted_text, reader_ui, content_format, model_name)

    if ok then
      -- Update notebook index directly (same as main.lua:updateNotebookIndex)
      local stats = Notebook.getStats(document_path)
      if stats then
        local index = G_reader_settings:readSetting("koassistant_notebook_index", {})
        index[document_path] = stats
        G_reader_settings:saveSetting("koassistant_notebook_index", index)
        G_reader_settings:flush()
      end

      local save = self.button_table and self.button_table:getButtonById("save_destinations")
      if save then
        local destinations = self:getSaveDestinations()
        if #destinations == 1 then
          save:setText(destinations[1].text, save.width)
          UIManager:setDirty(self, "ui", save.dimen)
        end
      end
      UIManager:show(Notification:new{
        text = _("Saved to notebook"),
        timeout = 2,
      })
    else
      UIManager:show(Notification:new{
        text = _("Failed to save: ") .. (err or "unknown error"),
        timeout = 3,
      })
    end
  end
end
