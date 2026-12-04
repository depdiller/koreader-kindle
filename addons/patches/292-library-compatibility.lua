local PluginLoader = require("pluginloader")
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local function isProjectTitle(path)
    return path and path:match("/projecttitle%.koplugin$") ~= nil
end

local function activeProjectTitle(plugins)
    for _, plugin in ipairs(plugins) do
        if isProjectTitle(plugin.path) and type(plugin.setupFileManagerDisplayMode) == "function" then
            return true
        end
    end
    return false
end

local installed = { standard = true }
local stock_browser_preference = "kindle_library_stock_coverbrowser_disabled"

local load = PluginLoader._load
function PluginLoader:_load(discovered)
    local candidates, simpleui = {}, {}
    local title_enabled = false
    for _, entry in ipairs(discovered) do
        if isProjectTitle(entry.path) then
            installed.projecttitle = true
        elseif entry.name == "simpleui.koplugin" then
            installed.simpleui = true
        end
        if entry.name == "simpleui.koplugin" and not entry.disabled then
            simpleui[#simpleui + 1] = entry
        else
            candidates[#candidates + 1] = entry
            if isProjectTitle(entry.path) and not entry.disabled then
                title_enabled = true
            end
        end
    end
    if not title_enabled or #simpleui == 0 then
        return load(self, discovered)
    end

    load(self, candidates)
    if not activeProjectTitle(self.enabled_plugins) then
        return load(self, simpleui)
    end

    -- The plugins both replace core browser methods. Keep the saved choices
    -- intact and expose SimpleUI's metadata in the Plugin Manager.
    local hint = _("Simple UI is inactive because Project: Title controls the library. Disable Project: Title in Plugin management and restart to use Simple UI.")
    local previous_count = #self.disabled_plugins
    for i, entry in ipairs(simpleui) do
        simpleui[i] = { main = entry.meta, meta = entry.meta, path = entry.path, disabled = true }
    end
    load(self, simpleui)
    for i = previous_count + 1, #self.disabled_plugins do
        self.disabled_plugins[i].description = hint
    end
    if G_reader_settings:nilOrTrue("simpleui_enabled") then
        UIManager:nextTick(function()
            local InfoMessage = require("ui/widget/infomessage")
            UIManager:show(InfoMessage:new{ text = hint, timeout = 8 })
        end)
    end
end

local genPluginManagerSubItem = PluginLoader.genPluginManagerSubItem
function PluginLoader:genPluginManagerSubItem(...)
    local enabled_plugins, disabled_plugins = self:loadPlugins()
    local names = {}
    for _, plugins in ipairs({ enabled_plugins, disabled_plugins }) do
        for _, plugin in ipairs(plugins) do
            if isProjectTitle(plugin.path) then
                -- Runtime callbacks look up "coverbrowser". The Plugin Manager
                -- must write "projecttitle", the key checked during discovery.
                names[plugin] = plugin.name
                plugin.name = "projecttitle"
            end
        end
    end
    local ok, items = pcall(genPluginManagerSubItem, self, ...)
    for plugin, name in pairs(names) do
        plugin.name = name
    end
    if not ok then error(items, 0) end
    return items
end

local FileManager = require("apps/filemanager/filemanager")
local setupLayout = FileManager.setupLayout
function FileManager:setupLayout()
    if self.simpleui and self.simpleui._orig_fm_setup then
        -- Simple UI wraps the chooser and instance event handlers after each build.
        self._navbar_inner = nil
        local handlers = self._kindle_simpleui_layout_handlers
        if handlers then
            self.onShow = handlers.onShow
            self.onCloseAllMenus = handlers.onCloseAllMenus
        else
            self._kindle_simpleui_layout_handlers = {
                onShow = rawget(self, "onShow"),
                onCloseAllMenus = rawget(self, "onCloseAllMenus"),
            }
        end
    end
    return setupLayout(self)
end

local createPluginInstance = PluginLoader.createPluginInstance
local simpleui_setup, previous_simpleui_setup
function PluginLoader:createPluginInstance(plugin, attr)
    if plugin.name ~= "simpleui" then return createPluginInstance(self, plugin, attr) end
    -- Moving between the reader and library creates a fresh Simple UI instance
    -- while the preceding instance's FileManager hook is still installed.
    if FileManager.setupLayout == simpleui_setup then
        FileManager.setupLayout = previous_simpleui_setup
    end
    local previous_setup = FileManager.setupLayout
    local ok, instance = createPluginInstance(self, plugin, attr)
    if ok and instance._orig_fm_setup == previous_setup and FileManager.setupLayout ~= previous_setup then
        previous_simpleui_setup = previous_setup
        simpleui_setup = FileManager.setupLayout
    end
    return ok, instance
end

local FileManagerMenu = require("apps/filemanager/filemanagermenu")
local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local Layout = require("kindle_action_layout")
local T = require("ffi/util").template
local library_order = require("ui/elements/filemanager_menu_order").filemanager_settings
table.insert(library_order, 1, "kindle_library_layout")

local layouts = {
    { key = "simpleui", label = _("Simple UI") },
    { key = "projecttitle", label = _("Project: Title") },
    { key = "standard", label = _("Standard KOReader") },
}

local function makeLibraryMenu(filemanager)
    local browser = PluginLoader:getPluginInstance("coverbrowser")
    local active = browser and isProjectTitle(browser.path) and "projecttitle"
        or filemanager._simpleui_plugin and "simpleui" or "standard"
    local function selectedLayout()
        local settings = G_reader_settings:readSetting("plugins_disabled") or {}
        if installed.projecttitle and not settings.projecttitle and settings.coverbrowser then return "projecttitle" end
        if installed.simpleui and not settings.simpleui
                and G_reader_settings:nilOrTrue("simpleui_enabled") then return "simpleui" end
        return "standard"
    end
    local function confirmRestart(label)
        local dialog
        local height = Layout.buttonHeight()
        dialog = ButtonDialog:new{
            title = T(_("%1 will be active after restart."), label),
            width_factor = 0.8,
            modal = true,
            buttons = {{
                {
                    text = _("Later"),
                    id = "later",
                    height = height,
                    font_bold = false,
                    callback = function() UIManager:close(dialog) end,
                },
                {
                    text = _("Restart KOReader"),
                    id = "restart",
                    height = height,
                    callback = function()
                        UIManager:close(dialog)
                        UIManager:restartKOReader()
                    end,
                },
            }},
        }
        UIManager:show(dialog)
    end

    local items = {}
    for _index, layout in ipairs(layouts) do
        if installed[layout.key] then
            items[#items + 1] = {
                text_func = function()
                    local selected = selectedLayout() == layout.key
                    if active == layout.key then
                        return T(_("%1 · Active now"), layout.label)
                    elseif selected then
                        return T(_("%1 · After restart"), layout.label)
                    end
                    return layout.label
                end,
                radio = true,
                checked_func = function() return active == layout.key end,
                callback = function(menu)
                    local changed = selectedLayout() ~= layout.key
                    if changed then
                        local settings = G_reader_settings:readSetting("plugins_disabled") or {}
                        if installed.simpleui then settings.simpleui = layout.key ~= "simpleui" or nil end
                        if installed.projecttitle then settings.projecttitle = layout.key ~= "projecttitle" or nil end
                        if layout.key == "projecttitle" then
                            if not G_reader_settings:has(stock_browser_preference) then
                                G_reader_settings:saveSetting(stock_browser_preference, settings.coverbrowser == true)
                            end
                            settings.coverbrowser = true
                        elseif G_reader_settings:has(stock_browser_preference) then
                            settings.coverbrowser = G_reader_settings:readSetting(stock_browser_preference) or nil
                            G_reader_settings:delSetting(stock_browser_preference)
                        end
                        if layout.key == "simpleui" then G_reader_settings:makeTrue("simpleui_enabled") end
                        G_reader_settings:saveSetting("plugins_disabled", settings)
                        G_reader_settings:flush()
                        PluginLoader.all_plugins = nil
                        if menu then menu:updateItems() end
                    end
                    if layout.key ~= active and Device:canRestart() then confirmRestart(layout.label) end
                end,
            }
        end
    end
    if browser and type(browser.setDisplayMode) == "function" then
        local manager = require("bookinfomanager")
        items[#items].separator = true
        for _, mode in ipairs({ { _("List"), "list_image_meta" }, { _("Grid"), "mosaic_image" } }) do
            local function isActive()
                local current = manager:getSetting("filemanager_display_mode") or ""
                local grid = current:match("^mosaic_") ~= nil
                return grid == (mode[2] == "mosaic_image")
            end
            items[#items + 1] = {
                text = mode[1],
                radio = true,
                checked_func = isActive,
                callback = function(menu)
                    if isActive() then return end
                    browser:setDisplayMode(mode[2])
                    if menu then menu:updateItems() end
                end,
            }
        end
    end
    return { text = _("Library layout"), sub_item_table = items }
end

local setUpdateItemTable = FileManagerMenu.setUpdateItemTable
function FileManagerMenu:setUpdateItemTable()
    self.menu_items.kindle_library_layout = makeLibraryMenu(self.ui)
    return setUpdateItemTable(self)
end
