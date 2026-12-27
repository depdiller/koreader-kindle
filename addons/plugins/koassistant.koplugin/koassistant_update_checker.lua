local json = require("json")
local logger = require("logger")
local Constants = require("koassistant_constants")
local lfs = require("libs/libkoreader-lfs")

-- Load _meta.lua from the plugin's own directory to avoid conflicts with other plugins
-- (assistant.koplugin also has _meta.lua, and require() might load the wrong one)
local function script_path()
   local str = debug.getinfo(2, "S").source:sub(2)
   return str:match("(.*/)")
end

local meta
local plugin_dir = script_path()
if plugin_dir then
    local meta_path = plugin_dir .. "_meta.lua"
    local ok, result = pcall(dofile, meta_path)
    if ok then
        meta = result
        logger.dbg("UpdateChecker: loaded _meta from:", meta_path, "plugin:", meta.name, "version:", meta.version)
    else
        logger.warn("UpdateChecker: failed to load _meta from plugin dir:", result)
        -- Fallback to require (may load wrong plugin's _meta)
        meta = require("_meta")
        logger.warn("UpdateChecker: fell back to require('_meta'), got plugin:", meta.name)
    end
else
    logger.warn("UpdateChecker: could not determine plugin dir, using require('_meta')")
    meta = require("_meta")
    logger.warn("UpdateChecker: loaded via require, got plugin:", meta.name)
end

local function canInstallUpdate(update_info)
    return plugin_dir and update_info.zip_url and not meta.project_managed
        and lfs.attributes(plugin_dir .. ".git", "mode") ~= "directory"
end

local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
-- Session flag to prevent multiple auto-checks per session
-- (NetworkMgr:runWhenOnline can fire multiple times if network state changes)
local _session_auto_check_done = false
local Activity = require("koassistant.transport.stream_activity")
local Versions = require("koassistant.transport.update_versions")
local Http = require("koassistant.transport.update_http")
local showRelease = require("koassistant.transport.release_popup")
local install = require("koassistant.transport.update_install")

local UpdateChecker = {}

-- Pending update info (deferred if streaming is active)
UpdateChecker.pending_update = nil

local function performUpdate(update_info)
    install(update_info, meta, plugin_dir)
end

local function showUpdatePopup(update_info)
    showRelease(update_info, meta, canInstallUpdate, performUpdate)
end

--- Show pending update popup if one was deferred during streaming
--- Called by stream_handler when streaming completes
function UpdateChecker.showPendingUpdate()
    if UpdateChecker.pending_update then
        local update_info = UpdateChecker.pending_update
        UpdateChecker.pending_update = nil
        -- Small delay to let streaming dialog close and viewer settle
        UIManager:scheduleIn(0.3, function()
            if Activity.isActive() then
                UpdateChecker.pending_update = UpdateChecker.pending_update or update_info
            else
                showUpdatePopup(update_info)
            end
        end)
    end
end

local AUTO_CHECK_TIMEOUT = 8    -- Timeout for automatic background checks (silent, non-intrusive)
local MANUAL_CHECK_TIMEOUT = 15 -- Longer timeout for user-initiated checks

local function notify(auto, message)
    if not auto then
        UIManager:show(InfoMessage:new{ text = message, timeout = 3 })
    end
end

local function processReleases(auto, include_prereleases, response_data)
    local ok, releases = pcall(json.decode, response_data)
    if not ok or type(releases) ~= "table" then
        if not ok then
            logger.err("Failed to parse GitHub API response:", releases)
        else
            logger.err("Failed to parse GitHub API response: expected array, got " .. type(releases),
                "data:", response_data:sub(1, 200))
        end
        notify(auto, "Failed to check for updates: Invalid response format")
        return
    end

    local latest_release, latest_version = Versions.latest(releases, include_prereleases)
    if not latest_release then
        notify(auto, "No releases found")
        return
    end

    local current_version = meta.version
    if type(current_version) ~= "string" then
        logger.err("Update check: current_version is not a string, type=" .. type(current_version)
            .. ", value=" .. tostring(current_version))
        notify(auto, "Update check failed: invalid current version format")
        return
    end
    if type(latest_version) ~= "string" then
        logger.err("Update check: latest_version is not a string, type=" .. type(latest_version)
            .. ", value=" .. tostring(latest_version))
        notify(auto, "Update check failed: invalid latest version format")
        return
    end

    local comparison = Versions.compare(current_version, latest_version)
    logger.info("Update check: current=" .. current_version .. ", latest=" .. latest_version .. ", comparison=" .. comparison)
    if comparison < 0 then
        local update_info = Versions.info(current_version, latest_version, latest_release)
        -- Check if streaming is active - if so, defer the popup
        if Activity.isActive() then
            logger.info("Update available but streaming active, deferring popup")
            UpdateChecker.pending_update = update_info
        else
            showUpdatePopup(update_info)
        end
    elseif comparison == 0 then
        notify(auto, "You are running the latest version (" .. current_version .. ")")
    else
        notify(auto, "You are running a development version (" .. current_version .. ")")
    end
end

function UpdateChecker.checkForUpdates(auto, include_prereleases)
    -- Prevent duplicate auto-checks within same session
    -- (NetworkMgr:runWhenOnline can fire multiple times if network state changes)
    if auto and _session_auto_check_done then
        logger.dbg("UpdateChecker: skipping duplicate auto-check this session")
        return
    end
    if auto then
        _session_auto_check_done = true
    end

    -- Default to including prereleases since we're in alpha/beta
    if include_prereleases == nil then
        include_prereleases = true
    end

    local timeout = auto and AUTO_CHECK_TIMEOUT or MANUAL_CHECK_TIMEOUT

    -- Show loading message only for manual checks (auto checks are silent)
    local loading_msg = nil
    if not auto then
        loading_msg = InfoMessage:new{
            text = "Checking for updates...",
        }
        UIManager:show(loading_msg)
        -- Force screen refresh to show loading message immediately
        UIManager:forceRePaint()
    end

    -- Helper to close loading message (no-op if auto check)
    local function closeLoading()
        if loading_msg then
            UIManager:close(loading_msg)
        end
    end

    -- Use subprocess with absolute timeout
    Http.fetch(Constants.GITHUB.API_URL, timeout, function(fetch_success, response_data)
        closeLoading()

        if fetch_success then
            processReleases(auto, include_prereleases, response_data)
        else
            logger.err("Failed to check for updates:", response_data)
            notify(auto, response_data == "Timeout"
                and "Failed to check for updates (timed out). Please try again."
                or "Failed to check for updates. Please check your internet connection.")
        end
    end)
end

function UpdateChecker.getCurrentVersion()
    return meta.version
end

function UpdateChecker.checkForUpdatesInBackground()
    -- Check for updates silently in the background
    UpdateChecker.checkForUpdates(true)
end

return UpdateChecker
