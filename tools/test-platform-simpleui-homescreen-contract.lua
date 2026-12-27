local fixture = dofile("tools/test-platform-simpleui-fixture.lua")

local function navigation(start, returnToFolder)
    local shown, active = 0, nil
    local f = fixture(function(deps, settings)
        function settings:readSetting(key)
            if key == "start_with" then return start end
        end
        function settings:isTrue(key)
            return key == "navbar_hs_return_to_book_folder" and returnToFolder
        end
        deps.sui_core.getWindowStack = function() return {} end
        deps.sui_bottombar.setActiveAndRefreshFM = function(plugin, tab)
            assert(tab == "homescreen")
            active = plugin.ui
        end
        deps.sui_homescreen = { show = function() shown = shown + 1 end }
    end)
    local fm = f.deps["apps/filemanager/filemanager"]
    local function library()
        local ui = f.open{ covers_fullscreen = true }
        ui.simpleui._goalTapCallback = f.noop
        ui.simpleui._registerTouchZones = f.noop
        fm.setupLayout(ui)
        fm.instance = ui
        f.UI:show(ui)
        return ui
    end
    local function close(ui)
        f.loader:finalize()
        if fm.instance == ui then fm.instance = nil end
        f.UI:close(ui)
    end
    local function reader(tearingDown)
        local ui = f.open{ name = "ReaderUI", covers_fullscreen = true, document = {} }
        assert(ui.simpleui.ui == ui)
        f.UI:show(ui)
        ui.tearing_down = tearingDown
        close(ui)
    end
    local ui = library()
    assert(shown == 0)
    local want = start == "homescreen_simpleui" and not returnToFolder
    for i = 1, 2 do
        close(ui)
        if i == 2 then reader(true) end -- Switch books without going back to the library.
        assert(shown == (want and i - 1 or 0))
        reader(false)
        ui = library()
        assert(shown == (want and i or 0), "unexpected number of Homescreen opens after reading")
        assert(active == (want and ui or nil), "wrong library owns the Homescreen")
    end
    close(ui)
    ui, active = nil, nil
    collectgarbage("collect")
    collectgarbage("collect")
    assert(not next(f.windows), "SimpleUI retained a reader or library after close")
end

-- SimpleUI catches an interrupted install internally. The next reader must
-- still see the original close installer and a clean UIManager.
local function interrupted()
    local f = fixture()
    local patches = f.deps.sui_patches
    local install, close = patches.installAll, patches.patchUIManagerClose
    local function fail() error("close install interrupted") end
    patches.patchUIManagerClose = fail
    f.deps.logger.err = f.noop
    local ui = { name = "ReaderUI", menu = { registerToMainMenu = f.noop } }
    assert(f.loader:createPluginInstance(f.plugin, { ui = ui, document = {} }))
    assert(patches.patchUIManagerClose == fail and patches.installAll == install)
    assert(f.UI.show == f.originalShow and f.UI.close == f.originalClose)
    patches.patchUIManagerClose = close
    f.loader:finalize()
    local nextUI = f.open{ name = "ReaderUI", document = {} }
    f.loader:finalize()
    f.UI:close(nextUI)
    assert(f.UI.show == f.originalShow and f.UI.close == f.originalClose)
end

interrupted()
navigation("homescreen_simpleui", false)
navigation("homescreen_simpleui", true)
navigation("filemanager", false)
print("SimpleUI returns to the chosen library screen after closing or switching books")
