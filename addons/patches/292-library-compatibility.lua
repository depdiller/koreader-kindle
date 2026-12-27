local root = require("datastorage"):getDataDir() .. "/patches/kindlehf/platform/"
local Library = dofile(root .. "library.lua")
local PluginLoader = require("pluginloader")
-- Load the UI dependencies in their original order, before FileManager.
require("ui/uimanager")
local sha256 = require("ffi/sha2").sha256
require("gettext")

local stock_browser_preference = "kindle_library_stock_coverbrowser_disabled"
local manual_migration = "kindle_library_legacy_projecttitle_migrated"
local function disabledPlugins()
    return G_reader_settings:readSetting("plugins_disabled") or {}
end

local ports = { discover = PluginLoader._discover }

function ports.stockPreference()
    return G_reader_settings:readSetting(stock_browser_preference)
end

function ports.restoreBrowser(change)
    local disabled = disabledPlugins()
    disabled.coverbrowser = change.coverbrowser
    disabled.projecttitle = change.projecttitle
    G_reader_settings:saveSetting("plugins_disabled", disabled)
    G_reader_settings:delSetting(stock_browser_preference)
    G_reader_settings:flush()
end

function ports.digest(path)
    local file = io.open(path .. "/main.lua", "rb")
    if not file then return end
    local source = file:read("*a")
    file:close()
    return source and sha256(source)
end

function ports.manualMigrated()
    return G_reader_settings:isTrue(manual_migration)
end

function ports.browserDisabled()
    return disabledPlugins().coverbrowser
end

function ports.enableBrowser()
    local disabled = disabledPlugins()
    disabled.coverbrowser = nil
    G_reader_settings:saveSetting("plugins_disabled", disabled)
end

function ports.finishMigration()
    G_reader_settings:makeTrue(manual_migration)
    G_reader_settings:flush()
end

function ports.preference()
    return disabledPlugins().simpleui, G_reader_settings:readSetting("simpleui_enabled")
end

function ports.saveChoice(change)
    local disabled = disabledPlugins()
    disabled.simpleui = change.disable_simpleui
    if change.enable_simpleui then G_reader_settings:makeTrue("simpleui_enabled") end
    G_reader_settings:saveSetting("plugins_disabled", disabled)
    G_reader_settings:flush()
end

function ports.invalidatePlugins()
    PluginLoader.all_plugins = nil
end

local service = dofile(root .. "library-service.lua")(Library, ports)
service.restoreBrowser()
function PluginLoader:_discover()
    return service.discover(self)
end

local FileManager = require("apps/filemanager/filemanager")
local Hooks = dofile(root .. "simpleui-hooks.lua")
local setupLayout = FileManager.setupLayout
function FileManager:setupLayout()
    Hooks.prepareLayout(self)
    return setupLayout(self)
end

local createPluginInstance = PluginLoader.createPluginInstance
local createSimpleUI = Hooks.constructor(FileManager, createPluginInstance)
function PluginLoader:createPluginInstance(plugin, attr)
    if plugin.name ~= "simpleui" then return createPluginInstance(self, plugin, attr) end
    return createSimpleUI(self, plugin, attr)
end

local FileManagerMenu = require("apps/filemanager/filemanagermenu")
local makeLibraryMenu = dofile(root .. "library-menu.lua")
local library_order = require("ui/elements/filemanager_menu_order").filemanager_settings
table.insert(library_order, 1, "kindle_library_layout")

local setUpdateItemTable = FileManagerMenu.setUpdateItemTable
function FileManagerMenu:setUpdateItemTable()
    local browser = PluginLoader:getPluginInstance("coverbrowser")
    self.menu_items.kindle_library_layout = makeLibraryMenu(self.ui, service, browser)
    return setUpdateItemTable(self)
end
