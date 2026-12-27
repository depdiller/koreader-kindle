-- Run from the repository root. Use KOReader's real plugin registry and event
-- propagation, and the bundled SimpleUI entry point and installAll implementation.
return function(configure)
    local function noop() end
    local function yes() return true end
    local function weak() return setmetatable({}, { __mode = "v" }) end
    local function originalShow(_, ...) return ... end
    local UI = { show = originalShow }
    local pending = {}
    function UI:unschedule(cb) pending[cb] = nil end
    function UI:scheduleIn(delay, cb)
        if delay == 60 then pending[cb] = true end
    end
    local function event(handler) return { handler = handler, args = {n = 0} } end
    local function originalClose(_, widget)
        widget:handleEvent(event("onCloseWidget"))
    end
    UI.close = originalClose
    local topbar = { TOTAL_TOP_H = function() return 0 end }
    function topbar.scheduleRefresh(plugin)
        plugin._topbar_timer = function() return plugin.ui end
        UI:scheduleIn(60, plugin._topbar_timer)
    end

    local fm = { setupLayout = noop, initGesListener = noop, updateTitleBarPath = noop }
    local dispatcher = { execute = noop }
    local chooser = { init = noop, changeToPath = noop }
    local menu = { new = noop, init = noop, updatePageInfo = noop }
    local paths = setmetatable({}, { __index = { new = noop } })
    local deps = {
        datastorage = { getDataDir = function() return "." end },
        device = { hasDPad = noop },
        dispatcher = dispatcher,
        gettext = function(s) return s end,
        logger = { err = function(...) error(table.concat({...}, " ")) end },
        readcollection = { renameCollection = noop, removeItem = noop },
        sui_config = {
            applyFirstRunDefaults = noop, migrateOldCustomSlots = noop,
            getCustomQAList = function() return {} end, loadTabConfig = function() return {} end,
        },
        sui_core = { applyGesturePriorityHandleEvent = noop, applyNavbarState = noop,
            wrapWithNavbar = function(inner) return {}, inner end },
        sui_foldercovers = { isEnabled = noop },
        sui_i18n = { install = noop },
        sui_topbar = topbar,
        sui_titlebar = { apply = noop },
        sui_bottombar = { TOTAL_H = function() return 1 end, registerTouchZones = noop },
        ["apps/filemanager/filemanager"] = fm,
        ["apps/filemanager/filemanagercollection"] = { onShowCollList = noop },
        ["apps/filemanager/filemanagerutil"] = { genBookInformationButton = noop },
        ["apps/filemanager/filemanagermenu"] = { getStartWithMenuTable = noop },
        ["ui/elements/filemanager_menu_order"] = { filemanager_settings = {} },
        ["ui/uimanager"] = UI,
        ["ui/widget/booklist"] = { new = noop },
        ["ui/widget/filechooser"] = chooser,
        ["ui/widget/menu"] = menu,
        ["ui/widget/pathchooser"] = paths,
        ["ui/widget/sortwidget"] = { new = noop },
    }
    local env = setmetatable({
        package = { loaded = deps },
        require = function(name) return deps[name] or {} end,
        G_reader_settings = { readSetting = noop, has = noop, nilOrTrue = yes },
    }, {__index = _G})
    if configure then configure(deps, env.G_reader_settings) end
    local function run(path) return setfenv(assert(loadfile(path)), env)() end
    function env.dofile(path)
        local name = assert(path:match("^%./patches/kindlehf/platform/([%w%-]+%.lua)$"))
        return run("addons/modules/kindlehf/platform/" .. name)
    end
    local frontend = "runtime/kindlehf-v2025.10/koreader/frontend/"
    for _, mod in ipairs({"ui/widget/eventlistener", "ui/widget/widget", "ui/widget/container/widgetcontainer"}) do
        deps[mod] = run(frontend .. mod .. ".lua")
    end
    local Widget = deps["ui/widget/container/widgetcontainer"]
    local loader = run(frontend .. "pluginloader.lua")
    local finalize = loader.finalize
    deps.pluginloader = loader
    loader.loaded_plugins = {}
    local simple = "runtime/plugins/simpleui.koplugin/"
    deps.sui_patches = run(simple .. "sui_patches.lua")
    local plugin = run(simple .. "main.lua")
    local execute = dispatcher.execute
    run("addons/patches/292-library-compatibility.lua")
    local setup = fm.setupLayout
    local windows, wrappers = weak(), weak()
    local serial = 0
    local function open(window)
        serial = serial + 1
        local ui = Widget:new(window or {})
        ui.menu = ui.menu or { registerToMainMenu = noop }
        local patchClose = deps.sui_patches.patchUIManagerClose
        local ok, instance = loader:createPluginInstance(plugin, { ui = ui, document = ui.document })
        assert(deps.sui_patches.patchUIManagerClose == patchClose)
        assert(ok and instance._orig_uimanager_show and loader:getPluginInstance("simpleui") == instance)
        assert(UI.show ~= originalShow and UI.close ~= originalClose)
        ui.simpleui = instance
        table.insert(ui, instance)
        windows[serial], wrappers[serial] = ui, UI.show
        return ui
    end

    return {
        deps = deps, settings = env.G_reader_settings, UI = UI, pending = pending,
        loader = loader, finalize = finalize, plugin = plugin, open = open,
        originalShow = originalShow, originalClose = originalClose, setup = setup,
        execute = execute, windows = windows, wrappers = wrappers, noop = noop,
    }
end
