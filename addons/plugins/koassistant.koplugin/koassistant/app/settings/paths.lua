local Device = require("device")
local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local DataStorage = require("datastorage")
local T = require("ffi/util").template

return function(AskGPT)
  -- Show PathChooser for custom export path
  function AskGPT:showExportPathPicker(revert_on_cancel)
    local PathChooser = require("ui/widget/pathchooser")

    local features = self.settings:readSetting("features") or {}
    -- Use KOReader's fallback chain: home_dir setting → Device.home_dir → DataStorage
    local start_path = G_reader_settings:readSetting("home_dir") or Device.home_dir or DataStorage:getDataDir()
    local current_path = features.export_custom_path or start_path

    local confirmed = false
    local self_ref = self

    local path_chooser = PathChooser:new{
      title = _("Select Export Folder"),
      path = current_path,
      select_directory = true,
      onConfirm = function(selected_path)
        confirmed = true
        features.export_custom_path = selected_path
        self_ref.settings:saveSetting("features", features)
        UIManager:show(InfoMessage:new{
          text = T(_("Export path set to:\n%1"), selected_path),
          timeout = 3,
        })
      end,
    }

    -- Revert dropdown to default if user cancels without picking a folder
    if revert_on_cancel then
      path_chooser.close_callback = function()
        if not confirmed then
          features.export_save_directory = "exports_folder"
          self_ref.settings:saveSetting("features", features)
          self_ref:updateConfigFromSettings()
        end
      end
    end

    UIManager:show(path_chooser)
  end

  --- Show path picker for notebook custom folder
  --- @param revert_to string|nil Previous location to revert to on cancel (nil = no revert)
  function AskGPT:showNotebookPathPicker(revert_to)
    local PathChooser = require("ui/widget/pathchooser")

    local features = self.settings:readSetting("features") or {}
    local start_path = G_reader_settings:readSetting("home_dir") or Device.home_dir or DataStorage:getDataDir()
    local current_path = features.notebook_custom_path or start_path

    local confirmed = false
    local self_ref = self

    local path_chooser = PathChooser:new{
      title = _("Select Notebook Folder"),
      path = current_path,
      select_directory = true,
      onConfirm = function(selected_path)
        confirmed = true
        features.notebook_custom_path = selected_path
        self_ref.settings:saveSetting("features", features)
        self_ref.settings:flush()
        UIManager:show(InfoMessage:new{
          text = T(_("Notebook folder set to:\n%1"), selected_path),
          timeout = 3,
        })
        -- Trigger migration offer if switching from another location
        if revert_to then
          self_ref:offerNotebookMigration(revert_to, "custom")
        end
      end,
    }

    -- Revert dropdown to previous location if user cancels
    if revert_to then
      path_chooser.close_callback = function()
        if not confirmed then
          features.notebook_save_location = revert_to
          self_ref.settings:saveSetting("features", features)
          self_ref:updateConfigFromSettings()
        end
      end
    end

    UIManager:show(path_chooser)
  end
end
