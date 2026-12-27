local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local DataStorage = require("datastorage")
local T = require("ffi/util").template

return function(AskGPT)
  --- Update notebook index for a document
  --- @param document_path string The document file path
  --- @param operation string "update" to add/update entry, "remove" to delete entry
  function AskGPT:updateNotebookIndex(document_path, operation)
    if not document_path then return end

    local index = G_reader_settings:readSetting("koassistant_notebook_index", {})

    if operation == "remove" then
      index[document_path] = nil
    else
      local Notebook = require("koassistant_notebook")
      local stats = Notebook.getStats(document_path)
      if stats then
        index[document_path] = stats
      else
        -- File doesn't exist, remove from index
        index[document_path] = nil
      end
    end

    G_reader_settings:saveSetting("koassistant_notebook_index", index)
    G_reader_settings:flush()
  end

  --- Get the notebook index
  --- @return table index Map of document_path -> {size, modified}
  function AskGPT:getNotebookIndex()
    return G_reader_settings:readSetting("koassistant_notebook_index", {})
  end

  --- Offer to migrate notebooks when save location changes
  --- If no notebooks exist, silently applies the new setting.
  --- If notebooks exist, shows confirmation dialog. Reverts on decline.
  --- @param old_location string Previous save location ("sidecar", "central", "custom")
  --- @param new_location string New save location
  function AskGPT:offerNotebookMigration(old_location, new_location)
    if old_location == new_location then return end

    local index = G_reader_settings:readSetting("koassistant_notebook_index", {})
    local count = 0
    for _ in pairs(index) do count = count + 1 end

    -- If index is empty but old location is a vault dir, try scanning for files
    if count == 0 and old_location ~= "sidecar" then
      local Notebook = require("koassistant_notebook")
      local old_base_dir
      if old_location == "central" then
        old_base_dir = DataStorage:getDataDir() .. "/koassistant_notebooks"
      else
        local features = self.settings:readSetting("features") or {}
        old_base_dir = features.notebook_custom_path
      end
      if old_base_dir then
        local rebuilt = Notebook.scanAndRebuildIndex(old_base_dir)
        if rebuilt > 0 then
          count = rebuilt
        end
      end
    end

    if count == 0 then
      -- No notebooks to migrate, just apply setting
      local features = self.settings:readSetting("features") or {}
      features.notebook_save_location = new_location
      self.settings:saveSetting("features", features)
      self.settings:flush()
      self:updateConfigFromSettings()
      return
    end

    -- Setting is currently reverted to old_location — only commit on accept
    local self_ref = self
    local ConfirmBox = require("ui/widget/confirmbox")
    UIManager:show(ConfirmBox:new{
      text = T(_("Move %1 notebook(s) to the new location?"), count),
      ok_text = _("Move"),
      ok_callback = function()
        -- Apply new setting
        local features = self_ref.settings:readSetting("features") or {}
        features.notebook_save_location = new_location
        self_ref.settings:saveSetting("features", features)
        self_ref.settings:flush()
        self_ref:updateConfigFromSettings()

        -- Run migration
        local Notebook = require("koassistant_notebook")
        local moved, failed = Notebook.migrateAll(old_location, new_location, features)

        if failed > 0 then
          UIManager:show(InfoMessage:new{
            text = T(_("Moved %1 notebooks. %2 failed."), moved, failed),
            timeout = 5,
          })
        else
          UIManager:show(InfoMessage:new{
            text = T(_("Moved %1 notebooks."), moved),
            timeout = 3,
          })
        end
      end,
      -- cancel: setting stays at old_location (already reverted by on_change)
    })
  end
end
