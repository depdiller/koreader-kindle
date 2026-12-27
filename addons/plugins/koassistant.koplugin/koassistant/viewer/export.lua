local ActionMenu = require("koassistant_ui.action_menu")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local showContentPicker = require("koassistant.viewer.picker").content

return function(ChatGPTViewer)
  function ChatGPTViewer:showExportDialog(anchor, parent)
    -- Show export dialog with options to copy or save to file
    local history = self._message_history or self.original_history
    if not history then
      UIManager:show(Notification:new{
        text = _("No chat to export"),
        timeout = 2,
      })
      return
    end

    local features = self.configuration and self.configuration.features or {}
    local export_setting = features.export_content or "global"
    local content_setting = (export_setting == "global") and (features.copy_content or "full") or export_setting
    local style = features.export_style or "markdown"

    -- Get book title and chat title for filename
    -- For unsaved chats: use prompt_action as title, current time as timestamp
    -- Priority: book_metadata > configuration > document path extraction
    local book_title = nil
    if features.book_metadata and features.book_metadata.title then
      book_title = features.book_metadata.title
    elseif self.configuration and self.configuration.book_title then
      book_title = self.configuration.book_title
    elseif self.configuration and self.configuration.document_path then
      -- Extract filename from path as fallback
      book_title = self.configuration.document_path:match("([^/\\]+)$") or nil
      if book_title then
        book_title = book_title:gsub("%.[^.]+$", "")  -- Remove extension
      end
    end
    local chat_title = history.prompt_action or nil  -- Action name for unsaved chats
    -- For unsaved chats, timestamp will be nil (uses current time)

    local Export = require("koassistant_export")
    local highlighted_text = self.original_highlighted_text
    local export_book_metadata = features.book_metadata
    local export_books_info = features.is_multi_book_context and features.books_info or nil

    -- Determine chat type for subfolder routing
    local document_path = self.configuration and self.configuration.document_path
    local chat_type = "book"
    if features.is_multi_book_context then
      chat_type = "multi_book"
    elseif not document_path or document_path == "" or document_path == "__GENERAL_CHATS__" then
      chat_type = "general"
    end

    local ChatActions = require("koassistant_ui.chat_actions")
    local export_spec = { style = style, book_title = book_title, chat_title = chat_title, timestamp = history.created_at }
    local function doSave(selected_content, target_dir, skip_book_title)
      local data = Export.fromHistory(history, highlighted_text, export_book_metadata, export_books_info)
      local text = Export.format(data, selected_content, style)

      if not text or text == "" then
        UIManager:show(InfoMessage:new{
          text = _("No content to export"),
          timeout = 2,
        })
        return
      end

      ChatActions.saveExport(text, target_dir, export_spec, skip_book_title)
    end

    -- Save to file directly (no copy-or-save choice — Copy button handles clipboard)
    local function performSave(selected_content)
      local dir_option = features.export_save_directory or "book_folder"

      if dir_option == "ask" then
        ChatActions.chooseExportFolder(self, function(path)
          doSave(selected_content, path, false)
        end)
      else
        -- Use configured directory
        local target_dir, dir_err, skip_book_title = Export.getDirectory(features, document_path, chat_type)
        if not target_dir then
          UIManager:show(InfoMessage:new{
            text = T(_("Invalid export directory: %1"), dir_err or "Unknown error"),
            timeout = 3,
          })
          return
        end
        doSave(selected_content, target_dir, skip_book_title)
      end
    end

    if content_setting == "ask" then
      showContentPicker(self, anchor, _("Export Content"), self.translate_view, performSave, parent)
    else
      ActionMenu.close(self)
      performSave(content_setting)
    end
  end

  --- Export cached content to file (simple_view only)
  -- Uses PathChooser to select directory, then saves with metadata header
  function ChatGPTViewer:exportCacheContent()
    local metadata = self.cache_metadata
    if not metadata then
      UIManager:show(InfoMessage:new{
        text = _("No export metadata available."),
      })
      return
    end

    local Export = require("koassistant_export")
    local DataStorage = require("datastorage")

    -- Default path from main export settings
    local default_path
    local features = self.configuration and self.configuration.features or {}
    local dir_option = features.export_save_directory or "exports_folder"

    if dir_option == "custom" and features.export_custom_path and features.export_custom_path ~= "" then
      default_path = features.export_custom_path
    elseif dir_option == "exports_folder" or dir_option == "ask" then
      default_path = DataStorage:getDataDir() .. "/koassistant_exports"
    else
      default_path = DataStorage:getDataDir()
    end

    local content = self._cache_content or self.text
    ActionMenu.showPathChooser(self, {
      title = _("Select export folder"),
      path = default_path,
      show_hidden = false,
      onConfirm = function(selected_path)
        -- Generate filename
        local filename = Export.getCacheFilename(
          metadata.book_title,
          metadata.cache_type,
          metadata.timestamp
        )
        local filepath = selected_path .. "/" .. filename

        -- Format content with metadata
        -- Use _cache_content (original text without info header) to avoid duplicating metadata
        local formatted = Export.formatCacheContent(content, metadata, "markdown")

        -- Save to file
        local success, err = Export.saveToFile(formatted, filepath)
        if success then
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
end
