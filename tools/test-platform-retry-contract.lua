-- Real PluginLoader + SimpleUI FileManager hooks. No SDL or ZIP required.
local function noop() end
local function run(path, env)
    return setfenv(assert(loadfile(path)), env)()
end

local function fixture(fm, throw_from_loader)
    local deps = {
        gettext = function(s) return s end,
        logger = { err = noop },
        sui_core = { applyGesturePriorityHandleEvent = noop },
        sui_config = { reset = noop },
        sui_foldercovers = { isEnabled = noop },
        ["ui/uimanager"] = { show = noop, close = noop },
        ["ui/widget/booklist"] = { new = noop },
        ["ui/widget/menu"] = { new = noop, init = noop, updatePageInfo = noop },
        ["ui/widget/sortwidget"] = { new = noop },
        ["apps/filemanager/filemanager"] = fm,
        ["apps/filemanager/filemanagercollection"] = { onShowCollList = noop },
        ["apps/filemanager/filemanagerutil"] = { genBookInformationButton = noop },
        ["apps/filemanager/filemanagermenu"] = { getStartWithMenuTable = noop },
        ["ui/elements/filemanager_menu_order"] = { filemanager_settings = {} },
        datastorage = { getDataDir = function() return "." end },
    }
    local env
    env = setmetatable({
        require = function(name)
            if name == "ui/widget/pathchooser" and not deps[name] then
                deps[name] = setmetatable({}, { __index = { new = noop } })
            end
            return deps[name] or {}
        end,
        package = { loaded = deps },
        G_reader_settings = { readSetting = noop, has = noop },
        dofile = function(path)
            local name = assert(path:match("^%./patches/kindlehf/platform/([%w%-]+%.lua)$"), path)
            return run("addons/modules/kindlehf/platform/" .. name, env)
        end,
    }, { __index = _G })
    local loader = run("runtime/kindlehf-v2025.10/koreader/frontend/pluginloader.lua", env)
    local patches = run("runtime/plugins/simpleui.koplugin/sui_patches.lua", env)
    deps.pluginloader, deps.sui_patches = loader, patches
    loader.loaded_plugins = {}
    if throw_from_loader then
        local create = loader.createPluginInstance
        function loader:createPluginInstance(plugin, attr)
            local ok, value = create(self, plugin, attr)
            if not ok then error(value, 0) end
            return ok, value
        end
    end
    run("addons/patches/292-library-compatibility.lua", env)
    return loader, patches, deps
end

local function verify(throw_from_loader)
    local calls = 0
    local function init() calls = calls + 1 end
    local fm = { setupLayout = noop, initGesListener = init }
    local loader, patches = fixture(fm, throw_from_loader)
    local install = patches.installAll
    local failure = {}
    local setup = fm.setupLayout
    local plugin = { name = "simpleui" }
    function plugin:new(instance)
        patches.patchFileManagerClass(instance)
        assert(fm.setupLayout ~= setup and fm.initGesListener ~= init)
        if instance.fail then error(failure, 0) end
        return instance
    end

    local called, ok, reason = pcall(loader.createPluginInstance, loader, plugin, {fail=true})
    if throw_from_loader then
        assert(not called and ok == failure)
    else
        assert(called and ok == nil and reason == failure)
    end
    assert(fm.setupLayout == setup and fm.initGesListener == init and patches.installAll == install)
    for attempt = 1, 2 do
        local success, instance = loader:createPluginInstance(plugin, {})
        assert(success and loader.loaded_plugins.simpleui == instance and patches.installAll == install)
        assert(instance._orig_fm_setup == setup and instance._orig_initGesListener == init)
        local swipes = 0
        fm.initGesListener({ registerTouchZones = function(_, zones)
            assert(zones[1].id == "filemanager_swipe")
            swipes = swipes + 1
        end })
        assert(calls == attempt and swipes == 1, "Duplicate gesture hook after retry")
    end
end

-- Exercise the bundled installAll, including failures swallowed by SimpleUI:init.
local function verifyLateFailure()
    local fm = { setupLayout = noop, initGesListener = noop, updateTitleBarPath = noop }
    local loader, patches, deps = fixture(fm)
    local ui, books = deps["ui/uimanager"], deps["ui/widget/booklist"]
    local menu, util = deps["ui/widget/menu"], deps["apps/filemanager/filemanagerutil"]
    local install = patches.installAll
    local setup = fm.setupLayout
    local plugin = { name = "simpleui" }
    function plugin:new(instance)
        local done, reason = pcall(patches.installAll, instance)
        if not done then instance.interrupted = reason end
        return instance
    end

    local function interrupt(step)
        local next_step, failure = patches[step], {}
        local show, close, new = ui.show, ui.close, books.new
        local menu_new, menu_init, pages = menu.new, menu.init, menu.updatePageInfo
        local nav, bookinfo = menu._simpleui_navpager_patched, util.genBookInformationButton
        local chooser = deps["ui/widget/pathchooser"]
        local chooser_new = chooser and rawget(chooser, "new")
        patches[step] = function()
            assert(ui.show ~= show and ui.close ~= close and books.new ~= new)
            error(failure, 0)
        end
        local called, ok, instance = pcall(loader.createPluginInstance, loader, plugin, {})
        patches[step] = next_step
        assert(called and ok and instance.interrupted == failure and patches.installAll == install)
        assert(ui.show == show and ui.close == close and books.new == new, "Leaked global UI hooks after " .. step)
        assert(menu.new == menu_new and menu.init == menu_init and menu.updatePageInfo == pages)
        assert(menu._simpleui_navpager_patched == nav and util.genBookInformationButton == bookinfo)
        assert(rawget(deps["ui/widget/pathchooser"], "new") == chooser_new)
    end

    interrupt("patchMenuInitForPagination")
    interrupt("patchBookInfoNavigation")
    assert(fm.setupLayout == setup and not menu._simpleui_navpager_patched)
    local ok, retry = loader:createPluginInstance(plugin, {})
    assert(ok and not retry.interrupted and menu._simpleui_navpager_patched)
    assert(retry._orig_uimanager_show == noop and retry._orig_uimanager_close == noop and retry._orig_booklist_new == noop)
    -- A failed subsequent installation must preserve the previous instance's shared hooks.
    interrupt("patchBookInfoNavigation")
    patches.teardownAll(retry)
    assert(ui.show == noop and ui.close == noop and books.new == noop and menu.new == noop)
end

verify(false)
verify(true)
verifyLateFailure()
print("SimpleUI restores FileManager and UI hooks after early and late installation failures")
