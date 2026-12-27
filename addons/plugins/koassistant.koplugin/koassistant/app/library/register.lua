local FileManager = require("apps/filemanager/filemanager")
local logger = require("logger")
local activeFileDialogPlugin = require("koassistant.app.library.active_plugin")

return function(AskGPT)
  local function generators()
    -- All KOA buttons (utilities + main) distributed across rows (max 4 per row)
    -- Row cache avoids recomputing for each row slot in the same dialog open
    -- The class-level generators can outlive the registering plugin.
    local row_generators = {}
    local row_keys = { "zzz_koassistant_1a", "zzz_koassistant_1b", "zzz_koassistant_1c" }
    for slot = 1, 3 do
      local row_index = slot
      row_generators[slot] = function(file, is_file, book_props)
        local plugin = activeFileDialogPlugin()
        if not plugin or (plugin.settings:readSetting("features") or {}).show_in_file_browser == false then return end
        local cache = plugin._file_dialog_row_cache
        if not cache or cache.file ~= file then
          cache = { file = file, rows = plugin:generateFileDialogRows(file, is_file, book_props) }
          plugin._file_dialog_row_cache = cache
        end
        return cache.rows and cache.rows[row_index]
      end
    end

    local multi_file_generator = function(file, is_file, book_props)
      local plugin = activeFileDialogPlugin()
      if plugin and (plugin.settings:readSetting("features") or {}).show_in_file_browser ~= false then
        return plugin:generateMultiSelectButtons(file, is_file, book_props)
      end
    end
    return row_keys, row_generators, multi_file_generator
  end


  -- Add file dialog buttons using the FileManager instance API
  function AskGPT:addFileDialogButtons()
    -- Prevent multiple registrations
    if self.file_dialog_buttons_added then
      logger.info("KOAssistant: File dialog buttons already registered, skipping")
      return true
    end

    -- Check if file browser integration is disabled
    local f = self.settings:readSetting("features") or {}
    if f.show_in_file_browser == false then
      logger.info("KOAssistant: File browser integration disabled")
      return true  -- Return true to prevent retry attempts
    end

    logger.info("KOAssistant: Attempting to add file dialog buttons")

    -- Load other managers carefully to avoid circular dependencies
    local FileManagerHistory, FileManagerCollection, FileManagerFileSearcher
    pcall(function()
      FileManagerHistory = require("apps/filemanager/filemanagerhistory")
    end)
    pcall(function()
      FileManagerCollection = require("apps/filemanager/filemanagercollection")
    end)
    pcall(function()
      FileManagerFileSearcher = require("apps/filemanager/filemanagerfilesearcher")
    end)

    local row_keys, row_generators, multi_file_generator = generators()
    local success_count = 0

    -- Method 1: Register via instance method if available
    if FileManager.instance and FileManager.instance.addFileDialogButtons then
      local success = pcall(function()
        for slot = 1, 3 do
          FileManager.instance:addFileDialogButtons(row_keys[slot], row_generators[slot])
        end
        FileManager.instance:addFileDialogButtons("zzz_koassistant_multi_select", multi_file_generator)
      end)

      if success then
        logger.info("KOAssistant: File dialog buttons registered via instance method")
        success_count = success_count + 1
      end
    end

    -- Method 2: Register on all widget classes using static method pattern (like CoverBrowser)
    -- This ensures buttons appear in History, Collections, and Search dialogs
    local widgets_to_register = {
      filemanager = FileManager,
      history = FileManagerHistory,
      collections = FileManagerCollection,
      filesearcher = FileManagerFileSearcher,
    }

    for widget_name, widget_class in pairs(widgets_to_register) do
      if widget_class and FileManager.addFileDialogButtons then
        logger.info("KOAssistant: Attempting to register buttons on " .. widget_name .. " class")
        local success, err = pcall(function()
          for slot = 1, 3 do
            FileManager.addFileDialogButtons(widget_class, row_keys[slot], row_generators[slot])
          end
          FileManager.addFileDialogButtons(widget_class, "zzz_koassistant_multi_select", multi_file_generator)
        end)

        if success then
          logger.info("KOAssistant: File dialog buttons registered on " .. widget_name)
          success_count = success_count + 1
        else
          logger.warn("KOAssistant: Failed to register buttons on " .. widget_name .. ": " .. tostring(err))
        end
      else
        if not widget_class then
          logger.warn("KOAssistant: Widget class " .. widget_name .. " not loaded")
        else
          logger.warn("KOAssistant: FileManager.addFileDialogButtons not available")
        end
      end
    end

    -- Log diagnostic information
    if success_count > 0 then
      -- Mark as registered to prevent duplicate attempts
      self.file_dialog_buttons_added = true
      -- Check what History/Collections/Search can see
      self:checkButtonVisibility()
      return true
    else
      logger.error("KOAssistant: Failed to register file dialog buttons with any method")
      return false
    end
  end

  function AskGPT:removeFileDialogButtons()
    -- Remove file dialog buttons when plugin is unloaded
    if not self.file_dialog_buttons_added then
      return
    end

    logger.info("KOAssistant: Removing file dialog buttons")

    local FileManagerHistory = require("apps/filemanager/filemanagerhistory")
    local FileManagerCollection = require("apps/filemanager/filemanagercollection")
    local FileManagerFileSearcher = require("apps/filemanager/filemanagerfilesearcher")

    -- Remove from instance if available
    if FileManager.instance and FileManager.instance.removeFileDialogButtons then
      pcall(function()
        FileManager.instance:removeFileDialogButtons("zzz_koassistant_1_utilities")
        FileManager.instance:removeFileDialogButtons("zzz_koassistant_2_main")
        FileManager.instance:removeFileDialogButtons("zzz_koassistant_multi_select")
      end)
    end

    -- Remove from all widget classes
    local widgets_to_clean = {
      filemanager = FileManager,
      history = FileManagerHistory,
      collections = FileManagerCollection,
      filesearcher = FileManagerFileSearcher,
    }

    for widget_name, widget_class in pairs(widgets_to_clean) do
      if widget_class and FileManager.removeFileDialogButtons then
        pcall(function()
          FileManager.removeFileDialogButtons(widget_class, "zzz_koassistant_1_utilities")
          FileManager.removeFileDialogButtons(widget_class, "zzz_koassistant_2_main")
          FileManager.removeFileDialogButtons(widget_class, "zzz_koassistant_multi_select")
        end)
      end
    end

    self.file_dialog_buttons_added = false
    logger.info("KOAssistant: File dialog buttons removed")
  end
end
