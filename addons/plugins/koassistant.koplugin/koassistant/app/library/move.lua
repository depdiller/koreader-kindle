local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")

return function(AskGPT)
  -- KOAssistant custom sidecar files to track during book moves
  -- These files are automatically moved when books are moved via FileManager
  -- Add new custom files here as they're implemented (e.g., notebooks, stats, annotations)
  local KOASSISTANT_SIDECAR_FILES = {
      "koassistant_notebook.md",
      "koassistant_cache.lua",  -- X-Ray/Recap response cache
      "koassistant_user_aliases.lua",  -- User-defined X-Ray search terms
      "koassistant_pinned.lua",  -- Pinned artifacts
  }

  -- Helper function to copy file content (fallback for cross-filesystem moves)
  -- Returns: success (boolean), error_message (string or nil)
  local function copyFileContent(src, dest)
      local src_file = io.open(src, "rb")
      if not src_file then
          return false, "Cannot open source file"
      end

      local content = src_file:read("*all")
      src_file:close()

      local dest_file = io.open(dest, "wb")
      if not dest_file then
          return false, "Cannot open destination file"
      end

      dest_file:write(content)
      dest_file:close()

      return true
  end

  -- Patch DocSettings.updateLocation() to keep chat index in sync and move custom sidecar files
  function AskGPT:patchDocSettingsForChatIndex()
    local DocSettings = require("docsettings")

    -- Only patch once
    if DocSettings._koassistant_patched then
      return
    end

    -- Save original function
    DocSettings._original_updateLocation = DocSettings.updateLocation

    -- Replace with patched version
    DocSettings.updateLocation = function(old_path, new_path, copy)
      -- Native copy/delete and same-path settings relocation keep KOAssistant's
      -- independent sidecars and indexes under the original path.
      if copy or not new_path or old_path == new_path then
        return DocSettings._original_updateLocation(old_path, new_path, copy)
      end

      -- Move custom sidecar files BEFORE calling KOReader's original function
      -- This way, when KOReader's purge() runs, our files are already gone
      -- and the old .sdr directory will be cleaned up automatically

      -- Ensure new .sdr directory exists before moving files
      local new_sidecar_dir = DocSettings:getSidecarDir(new_path)
      util.makePath(new_sidecar_dir)

      for _idx, filename in ipairs(KOASSISTANT_SIDECAR_FILES) do
        local old_sidecar = DocSettings:getSidecarDir(old_path) .. "/" .. filename
        local new_sidecar = new_sidecar_dir .. "/" .. filename

        if lfs.attributes(old_sidecar, "mode") == "file" then
          logger.dbg("KOAssistant: Moving sidecar file:", filename)

          -- Try os.rename first (works for same filesystem)
          local success, err = os.rename(old_sidecar, new_sidecar)

          if success then
            logger.info("KOAssistant: Moved sidecar file:", filename)
          else
            -- Fallback: copy+delete for cross-filesystem moves
            logger.dbg("KOAssistant: os.rename failed, trying copy+delete:", err)

            local copy_ok, copy_err = copyFileContent(old_sidecar, new_sidecar)
            if copy_ok then
              os.remove(old_sidecar)
              logger.info("KOAssistant: Moved sidecar file (cross-filesystem):", filename)
            else
              logger.err("KOAssistant: Failed to move sidecar file", filename, ":", copy_err)
            end
          end
        end
      end

      -- Now call KOReader's original function
      -- Our files are gone, so purge() will successfully remove the old .sdr directory
      DocSettings._original_updateLocation(old_path, new_path, copy)

      -- Update KOAssistant chat index (after KOReader's work is done)
      local chat_index = G_reader_settings:readSetting("koassistant_chat_index", {})
      if chat_index[old_path] then
        chat_index[new_path] = chat_index[old_path]
        chat_index[old_path] = nil
        G_reader_settings:saveSetting("koassistant_chat_index", chat_index)
        logger.info("KOAssistant: Updated chat index for moved file")
      end

      -- Update KOAssistant notebook index
      local notebook_index = G_reader_settings:readSetting("koassistant_notebook_index", {})
      if notebook_index[old_path] then
        notebook_index[new_path] = notebook_index[old_path]
        notebook_index[old_path] = nil
        G_reader_settings:saveSetting("koassistant_notebook_index", notebook_index)
        logger.info("KOAssistant: Updated notebook index for moved file")
      end

      -- Update KOAssistant artifact index
      local artifact_index = G_reader_settings:readSetting("koassistant_artifact_index", {})
      if artifact_index[old_path] then
        artifact_index[new_path] = artifact_index[old_path]
        artifact_index[old_path] = nil
        G_reader_settings:saveSetting("koassistant_artifact_index", artifact_index)
        logger.info("KOAssistant: Updated artifact index for moved file")
      end

      -- Flush settings once after all index updates
      G_reader_settings:flush()
    end

    DocSettings._koassistant_patched = true
    logger.info("KOAssistant: DocSettings.updateLocation() patched for sidecar file tracking")
  end
end
