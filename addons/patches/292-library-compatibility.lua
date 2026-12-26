local DataStorage = require("datastorage")
local Library = dofile(DataStorage:getDataDir() .. "/patches/kindlehf/platform/library.lua")
local PluginLoader = require("pluginloader")
local UIManager = require("ui/uimanager")
local sha256 = require("ffi/sha2").sha256
local _ = require("gettext")

local installed = { standard = true }
local stock_browser_preference = "kindle_library_stock_coverbrowser_disabled"
local manual_migration = "kindle_library_legacy_projecttitle_migrated"
-- main.lua from the optional Project: Title 2025.10-v3.6 distributed with KindleHF.
local legacy_projecttitle_sha256 = "d0ee38248c1792f8dae2ac629c8dd1d721c9d695bb51949757b2757f1c3b8209"

-- Earlier builds disabled CoverBrowser when Project: Title was selected.
if G_reader_settings:has(stock_browser_preference) then
    local disabled = G_reader_settings:readSetting("plugins_disabled") or {}
    disabled.coverbrowser = G_reader_settings:readSetting(stock_browser_preference) or nil
    disabled.projecttitle = true
    G_reader_settings:saveSetting("plugins_disabled", disabled)
    G_reader_settings:delSetting(stock_browser_preference)
    G_reader_settings:flush()
end

local function isLegacyProjectTitle(entry)
    if entry.name ~= "projecttitle.koplugin" then return false end
    local file = io.open(entry.path .. "/main.lua", "rb")
    if not file then return false end
    local source = file:read("*a")
    file:close()
    return source and sha256(source) == legacy_projecttitle_sha256
end

local discover = PluginLoader._discover
local function discoverLibraryPlugins(loader)
    local discovered = discover(loader)
    installed.simpleui = nil
    local manual_projecttitle
    for i = #discovered, 1, -1 do
        local entry = discovered[i]
        if entry.name == "simpleui.koplugin" then
            installed.simpleui = true
        elseif isLegacyProjectTitle(entry) then
            manual_projecttitle = manual_projecttitle or not entry.disabled
            table.remove(discovered, i)
        end
    end
    return discovered, manual_projecttitle
end

function PluginLoader:_discover()
    local discovered, manual_projecttitle = discoverLibraryPlugins(self)
    if manual_projecttitle and not G_reader_settings:isTrue(manual_migration) then
        -- The previous release told users to disable CoverBrowser in Plugin management.
        local disabled = G_reader_settings:readSetting("plugins_disabled") or {}
        if disabled.coverbrowser then
            disabled.coverbrowser = nil
            G_reader_settings:saveSetting("plugins_disabled", disabled)
            discovered = discoverLibraryPlugins(self)
        end
        G_reader_settings:makeTrue(manual_migration)
        G_reader_settings:flush()
    end
    return discovered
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

-- installAll changes shared classes in stages. teardownAll would also remove
-- hooks owned by a previous instance (including the session-wide Dispatcher).
-- Restore only the slots installed by this version of sui_patches. Keep raw
-- values so inherited constructors do not get pinned to a stale parent method.
local simpleui_hooks = {
    { "apps/filemanager/filemanager", "setupLayout", "initGesListener", "handleEvent",
        "_simpleui_gesture_priority_applied", "_simpleui_ges_patched", "updateTitleBarPath" },
    { "apps/filemanager/filemanagermenu", "getStartWithMenuTable",
        "_simpleui_startwith_patched", "_simpleui_startwith_orig" },
    { "ui/widget/booklist", "new" },
    { "apps/filemanager/filemanagercollection", "onShowCollList", "updateCollListItemTable", "getCollectionTitle" },
    { "readcollection", "removeCollection", "renameCollection", "addItem",
        "addItemsMultiple", "addRemoveItemMultiple", "removeItem" },
    { "ui/widget/sortwidget", "new" },
    { "ui/widget/pathchooser", "new" },
    { "ui/uimanager", "show", "close" },
    { "ui/widget/menu", "new", "init", "updatePageInfo", "_simpleui_navpager_patched" },
    { "sui_patches", "_getNavbarTarget", "_subtitleEnabled", "_setPageSubtitle" },
    { "apps/filemanager/filemanagerutil", "genBookInformationButton", "_simpleui_bookinfo_nav_patched" },
}

local function saveSimpleUIHooks()
    local saved = {}
    for i, fields in ipairs(simpleui_hooks) do
        local class = package.loaded[fields[1]]
        local values = { class }
        if type(class) == "table" then
            for j = 2, #fields do values[j] = rawget(class, fields[j]) end
        end
        saved[i] = values
    end
    return function()
        for i = #simpleui_hooks, 1, -1 do
            local fields = simpleui_hooks[i]
            -- FileManager loads the classes above except PathChooser, which
            -- can first load during installation and inherits its constructor.
            local class = package.loaded[fields[1]]
            local previous = saved[i][1]
            if type(class) == "table" and (class == previous or (not previous and fields[1] == "ui/widget/pathchooser")) then
                for j = #fields, 2, -1 do rawset(class, fields[j], saved[i][j]) end
            end
        end
    end
end

local createPluginInstance = PluginLoader.createPluginInstance
local simpleui_setup, previous_simpleui_setup
local simpleui_listener, previous_simpleui_listener
function PluginLoader:createPluginInstance(plugin, attr)
    if plugin.name ~= "simpleui" then return createPluginInstance(self, plugin, attr) end
    -- Moving between the reader and library creates a fresh Simple UI instance
    -- while the preceding instance's FileManager hook is still installed.
    if FileManager.setupLayout == simpleui_setup then
        FileManager.setupLayout = previous_simpleui_setup
    end
    if FileManager.initGesListener == simpleui_listener then
        FileManager.initGesListener = previous_simpleui_listener
    end
    local previous_setup, previous_listener = FileManager.setupLayout, FileManager.initGesListener
    local restore = saveSimpleUIHooks()

    -- SimpleUI:init catches errors from installAll internally. Track completion
    -- across that catch as well as constructor failures reported by PluginLoader.
    local patches = package.loaded.sui_patches
    local install = patches and patches.installAll
    local installing = false
    if install then
        patches.installAll = function(...)
            installing = true
            install(...)
            installing = false
        end
    end
    local called, ok, instance = pcall(createPluginInstance, self, plugin, attr)
    if install then patches.installAll = install end
    if not called or not ok or installing then
        restore()
        if not called then error(ok, 0) end
        return ok, instance
    end
    if instance._orig_fm_setup == previous_setup and FileManager.setupLayout ~= previous_setup then
        previous_simpleui_setup = previous_setup
        simpleui_setup = FileManager.setupLayout
    end
    if instance._orig_initGesListener == previous_listener and FileManager.initGesListener ~= previous_listener then
        previous_simpleui_listener = previous_listener
        simpleui_listener = FileManager.initGesListener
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
    { key = "standard", label = _("Standard KOReader") },
}

local function makeLibraryMenu(filemanager)
    local browser = PluginLoader:getPluginInstance("coverbrowser")
    local active = filemanager._simpleui_plugin and "simpleui" or "standard"
    local function selectedLayout()
        local disabled = G_reader_settings:readSetting("plugins_disabled") or {}
        return Library.selected(installed.simpleui, disabled.simpleui,
            G_reader_settings:readSetting("simpleui_enabled"))
    end
    local function confirmRestart(label, key)
        local dialog
        local function dismiss()
            if filemanager._library_restart ~= dialog or not UIManager:isWidgetShown(dialog) then return end
            UIManager:close(dialog)
            if filemanager._library_restart ~= dialog then return end
            filemanager._library_restart = nil
            return true
        end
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
                    callback = dismiss,
                },
                {
                    text = _("Restart KOReader"),
                    id = "restart",
                    height = height,
                    callback = function()
                        if dismiss() and selectedLayout() == key then UIManager:restartKOReader() end
                    end,
                },
            }},
        }
        UIManager:show(dialog)
        filemanager._library_restart = dialog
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
                    if not installed[layout.key] then return end
                    local change = Library.choose(selectedLayout(), layout.key)
                    if change then
                        local settings = G_reader_settings:readSetting("plugins_disabled") or {}
                        if installed.simpleui then settings.simpleui = change.disable_simpleui end
                        if change.enable_simpleui then G_reader_settings:makeTrue("simpleui_enabled") end
                        G_reader_settings:saveSetting("plugins_disabled", settings)
                        G_reader_settings:flush()
                        PluginLoader.all_plugins = nil
                        if menu then menu:updateItems() end
                    end
                    if layout.key ~= active and Device:canRestart() then confirmRestart(layout.label, layout.key) end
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
