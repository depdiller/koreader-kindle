-- Real PluginLoader + SimpleUI FileManager hooks. No SDL or ZIP required.
local function noop() end
local function run(path, env)
    return setfenv(assert(loadfile(path)), env)()
end

local function verify(throw_from_loader)
    local calls = 0
    local function init() calls = calls + 1 end
    local fm = { setupLayout = noop, initGesListener = init }
    local deps = {
        gettext = function(s) return s end,
        logger = { err = noop },
        sui_core = { applyGesturePriorityHandleEvent = noop },
        ["apps/filemanager/filemanager"] = fm,
        ["ui/elements/filemanager_menu_order"] = { filemanager_settings = {} },
        datastorage = { getDataDir = function() return "." end },
    }
    local env = setmetatable({
        require = function(name) return deps[name] or {} end,
        package = { loaded = deps },
        G_reader_settings = { readSetting = noop, has = noop },
        dofile = function() return dofile("addons/modules/kindlehf/platform/library.lua") end,
    }, { __index = _G })
    local loader = run("runtime/kindlehf-v2025.10/koreader/frontend/pluginloader.lua", env)
    local patches = run("runtime/plugins/simpleui.koplugin/sui_patches.lua", env)
    deps.pluginloader, deps.sui_patches = loader, patches
    loader.loaded_plugins = {}
    local install = patches.installAll
    local failure = {}
    if throw_from_loader then
        local create = loader.createPluginInstance
        function loader:createPluginInstance(plugin, attr)
            local ok, value = create(self, plugin, attr)
            if not ok then error(value, 0) end
            return ok, value
        end
    end
    run("addons/patches/292-library-compatibility.lua", env)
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

verify(false)
verify(true)
print("SimpleUI restores FileManager after a rejected constructor or a thrown loader error")
