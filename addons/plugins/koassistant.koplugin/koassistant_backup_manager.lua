local DataStorage = require("datastorage")

local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

-- Get plugin directory by normalizing the path
local function getPluginDir()
    local data_dir = DataStorage:getDataDir()
    -- data_dir is typically: /path/to/koreader
    -- plugin_dir should be: /path/to/koreader/plugins/koassistant.koplugin
    -- Some KOReader installs use: /path/to/.adds/koreader
    -- In that case plugins are in: /path/to/.adds/koreader/../plugins/koassistant.koplugin

    -- Try direct path first (most common)
    local direct_path = data_dir .. "/plugins/koassistant.koplugin"
    if lfs.attributes(direct_path .. "/main.lua", "mode") == "file" then
        return direct_path
    end

    -- Try parent directory (e-reader installations)
    local parent_path = data_dir:gsub("/[^/]+$", "") .. "/plugins/koassistant.koplugin"
    if lfs.attributes(parent_path .. "/main.lua", "mode") == "file" then
        return parent_path
    end

    -- Fallback to current method (with ..)
    return data_dir .. "/../plugins/koassistant.koplugin"
end

local BackupManager = {
    BACKUP_DIR = DataStorage:getDataDir() .. "/koassistant_backups",
    BACKUP_VERSION = "1.0",
    PLUGIN_DIR = getPluginDir(),
    SETTINGS_DIR = DataStorage:getSettingsDir(),
    CHAT_DIR = DataStorage:getDataDir() .. "/koassistant_chats",
    RESTORE_POINT_RETENTION_DAYS = 7,
    LOCK_FILE = DataStorage:getDataDir() .. "/koassistant_backups/.backup_lock",
    LOCK_TIMEOUT = 300,  -- 5 minutes
}

function BackupManager:new()
    local manager = {}
    setmetatable(manager, self)
    self.__index = self

    -- Ensure backup directory exists
    self:_ensureBackupDirectory()

    -- Clean up stale temp directories and locks
    self:_cleanupStaleTempDirs()
    self:_cleanupStaleLocks()

    -- Log paths for debugging
    logger.dbg("BackupManager: PLUGIN_DIR =", self.PLUGIN_DIR)
    logger.dbg("BackupManager: Domains dir exists:", lfs.attributes(self.PLUGIN_DIR .. "/domains", "mode"))
    logger.dbg("BackupManager: Behaviors dir exists:", lfs.attributes(self.PLUGIN_DIR .. "/behaviors", "mode"))

    return manager
end

local function readerSettings()
    return G_reader_settings
end

local RestoreFiles = require("koassistant_restore_files")
BackupManager._restoreLegacyChats = RestoreFiles.legacy

local Workspace = require("koassistant.storage.backup.workspace")
BackupManager._ensureBackupDirectory = Workspace._ensureBackupDirectory
BackupManager._sanitizePath = Workspace._sanitizePath
BackupManager._acquireLock = Workspace._acquireLock
BackupManager._releaseLock = Workspace._releaseLock
BackupManager._cleanupStaleLocks = Workspace._cleanupStaleLocks
BackupManager._cleanupStaleTempDirs = Workspace._cleanupStaleTempDirs
BackupManager._removeTempDir = Workspace._removeTempDir

local Catalog = require("koassistant.storage.backup.catalog")
BackupManager._getTimestamp = Catalog._getTimestamp
BackupManager._getDateString = Catalog._getDateString
BackupManager._getDirectorySize = Catalog._getDirectorySize
BackupManager._getFileSize = Catalog._getFileSize
BackupManager._formatSize = Catalog._formatSize
BackupManager.listBackups = Catalog.listBackups
BackupManager.deleteBackup = Catalog.deleteBackup
BackupManager.cleanupOldRestorePoints = Catalog.cleanupOldRestorePoints

local Archive = require("koassistant.storage.backup.archive")
BackupManager._copyFile = Archive._copyFile
BackupManager._copyDirectory = Archive._copyDirectory
BackupManager._createArchive = Archive._createArchive
BackupManager._extractArchive = Archive._extractArchive

local Manifest = require("koassistant.storage.backup.manifest")
BackupManager._encodeJSON = Manifest._encodeJSON
BackupManager._createManifest = Manifest._createManifest
BackupManager._parseManifest = Manifest._parseManifest

local Decode = require("koassistant.storage.backup.decode")
BackupManager._decodeJSON = Decode._decodeJSON

local Inventory = require("koassistant.storage.backup.inventory")
BackupManager._countItems = Inventory._countItems

local Export = require("koassistant.storage.backup.export")
BackupManager.exportAllChatsToTable = Export.exportAllChatsToTable

local Validation = require("koassistant.storage.backup.validation")
BackupManager.validateBackup = Validation.validateBackup
BackupManager._validateActionOverrides = Validation._validateActionOverrides
BackupManager._validateCustomActions = Validation._validateCustomActions

local RestorePoints = require("koassistant.storage.backup.restore_points")(readerSettings, RestoreFiles)
BackupManager.createRestorePoint = RestorePoints.createRestorePoint
BackupManager.restoreChatsFromJSON = RestorePoints.restoreChatsFromJSON

local Create = require("koassistant.storage.backup.create")(require("koassistant.storage.backup.stage"))
BackupManager.createBackup = Create.createBackup

local Restore = require("koassistant.storage.backup.restore")(
    require("koassistant.storage.backup.restore_settings"), require("koassistant.storage.backup.restore_content"))
BackupManager.restoreBackup = Restore.restoreBackup

return BackupManager
