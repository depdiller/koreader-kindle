local logger = require("logger")
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local Device = require("device")
local NetworkMgr = require("ui/network/manager")
local T = require("ffi/util").template
local _ = require("koassistant_gettext")
local Files = require("koassistant.transport.update_files")
local Http = require("koassistant.transport.update_http")

local function canDownload(update_info, meta, plugin_dir)
    if meta.project_managed then
        UIManager:show(InfoMessage:new{
            text = _("Install KOAssistant updates from the Kindle project ZIP."),
            timeout = 5,
        })
        return false
    end

    -- Guard: don't update git-based dev installs (would destroy repo)
    if lfs.attributes(plugin_dir .. ".git", "mode") == "directory" then
        UIManager:show(InfoMessage:new{
            text = _("Auto-update is disabled for git-based installs. Please use git pull instead."),
            timeout = 5,
        })
        return false
    end

    if not update_info.zip_url then
        UIManager:show(InfoMessage:new{
            text = _("No download URL available for this release. Please update manually."),
            timeout = 5,
        })
        return false
    end

    -- Guard: need network
    if not NetworkMgr:isOnline() then
        UIManager:show(InfoMessage:new{
            text = _("No network connection. Please connect and try again."),
            timeout = 3,
        })
        return false
    end
    return true
end

-- Helper to clean up temp files and show error
local function updateFailed(msg, cleanup_paths)
    for _idx, path in ipairs(cleanup_paths or {}) do
        local attr = lfs.attributes(path, "mode")
        if attr == "file" then
            os.remove(path)
        elseif attr == "directory" then
            ffiutil.purgeDir(path)
        end
    end
    UIManager:show(InfoMessage:new{
        text = T(_("Update failed: %1"), msg),
        timeout = 8,
    })
end

return function(update_info, meta, plugin_dir)
    if not canDownload(update_info, meta, plugin_dir) then return end

    -- Compute paths - all siblings in plugins/ directory for atomic renames
    local plugin_path = plugin_dir:gsub("/$", "")  -- Remove trailing slash
    local plugins_parent = plugin_path:match("(.*/)")  -- Parent directory
    local archive_path = plugins_parent .. "koassistant.koplugin_update.zip"
    local staging_path = plugins_parent .. "koassistant.koplugin_staging"
    local preserve_path = plugins_parent .. "koassistant.koplugin_userfiles"
    local backup_base = plugins_parent .. "koassistant.koplugin.backup"

    local function prepare(install_msg)
        -- Step 2: Extract to staging directory
        -- Clean up any leftover staging dir
        if lfs.attributes(staging_path, "mode") == "directory" then
            ffiutil.purgeDir(staging_path)
        end
        lfs.mkdir(staging_path)

        local extract_ok = Device:unpackArchive(archive_path, staging_path, true)
        if not extract_ok then
            UIManager:close(install_msg)
            updateFailed(_("Failed to extract update archive"), { archive_path, staging_path })
            return false
        end

        -- Step 3: Verify extracted plugin
        local verify_ok, verify_err = Files.verify(staging_path, update_info.latest_version)
        if not verify_ok then
            UIManager:close(install_msg)
            updateFailed(verify_err, { archive_path, staging_path })
            return false
        end

        -- Step 4: Preserve user files
        if lfs.attributes(preserve_path, "mode") == "directory" then
            ffiutil.purgeDir(preserve_path)
        end
        local preserve_ok, preserve_err = Files.preserve(plugin_path, preserve_path)
        if not preserve_ok then
            UIManager:close(install_msg)
            updateFailed(preserve_err, { archive_path, staging_path, preserve_path })
            return false
        end
        return true
    end

    local function complete(install_msg, backup_path)
        -- Step 7: Restore user files (non-fatal)
        local restore_ok, restore_err = Files.restore(preserve_path, plugin_path)
        if not restore_ok then
            logger.warn("UpdateChecker: user file restore issue:", restore_err)
        end

        -- Step 8: Cleanup (non-fatal)
        pcall(os.remove, archive_path)
        pcall(ffiutil.purgeDir, backup_path)
        pcall(ffiutil.purgeDir, preserve_path)

        UIManager:close(install_msg)

        -- Show success and ask for restart
        local restart_msg = T(_("KOAssistant updated to version %1.\n\nPlease restart KOReader to use the new version."), update_info.latest_version)
        if not restore_ok then
            restart_msg = restart_msg .. "\n\n" .. _("Note: Some user files (API keys, custom actions) may need to be reconfigured.")
        end

        UIManager:askForRestart(restart_msg)
    end

    local function swap(install_msg)
        -- Step 5: Atomic swap - old plugin -> backup
        local backup_path = Files.backupPath(backup_base)
        local mv_ret = ffiutil.execute(Files.move, plugin_path, backup_path)
        if mv_ret ~= 0 then
            UIManager:close(install_msg)
            updateFailed(_("Failed to move current plugin to backup"), { archive_path, staging_path, preserve_path })
            return
        end

        -- Step 6: Atomic swap - staging -> plugin dir
        mv_ret = ffiutil.execute(Files.move, staging_path, plugin_path)
        if mv_ret ~= 0 then
            -- CRITICAL: Restore from backup
            logger.err("UpdateChecker: CRITICAL - staging move failed, restoring backup")
            local restore_ret = ffiutil.execute(Files.move, backup_path, plugin_path)
            UIManager:close(install_msg)
            if restore_ret ~= 0 then
                logger.err("UpdateChecker: CRITICAL - backup restore also failed!")
                updateFailed(_("Failed to install update AND failed to restore previous version. Backup is at: ") .. backup_path, { archive_path, preserve_path })
            else
                updateFailed(_("Failed to install new plugin version. Previous version restored."), { archive_path, preserve_path })
            end
            return
        end
        complete(install_msg, backup_path)
    end

    -- Show download progress
    local progress_msg = InfoMessage:new{
        text = T(_("Downloading update %1..."), update_info.latest_version),
    }
    UIManager:show(progress_msg)
    UIManager:forceRePaint()

    -- Step 1: Download
    Http.download(update_info.zip_url, archive_path, function(dl_success, dl_error)
        UIManager:close(progress_msg)

        if not dl_success then
            updateFailed(dl_error or _("Download failed"), { archive_path })
            return
        end

        -- Show install progress
        local install_msg = InfoMessage:new{
            text = T(_("Installing update %1..."), update_info.latest_version),
        }
        UIManager:show(install_msg)
        UIManager:forceRePaint()
        if prepare(install_msg) then swap(install_msg) end
    end)
end
