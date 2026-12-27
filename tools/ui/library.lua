local scenarioDir = assert(os.getenv("KINDLE_UI_DIR")) .. "/library/"
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local FileManager = require("apps/filemanager/filemanager")
local ReaderUI = require("apps/reader/readerui")
local PluginLoader = require("pluginloader")
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local util = require("util")

return function(reader, _, output, finish)
    local filename = assert(os.getenv("KINDLE_LOCKED_PDF"))
    local directory, basename = util.splitFilePathName(filename)
    local screen = Device.screen
    local switch_stage = os.getenv("KINDLE_LIBRARY_SWITCH_STAGE")
    local function shot(name)
        UIManager:forceRePaint()
        screen:shot(output .. "/" .. name .. ".png")
    end
    local function checkSimpleUI()
        local fm = assert(FileManager.instance)
        assert(fm._simpleui_plugin and fm._navbar_container and fm._navbar_topbar,
            "The library does not use Simple UI")
        return fm
    end
    local function layoutMenu(fm)
        fm.menu:setUpdateItemTable()
        local sorter = require("ui/menusorter")
        local tabs = fm.menu.tab_item_table
        local settings = assert(sorter:findById(tabs, "filemanager_settings"))
        local item = assert(sorter:findById(settings.sub_item_table or settings, "kindle_library_layout"),
            "Library layout is absent from File browser settings")
        assert(item.text == "Library layout")
        return item.sub_item_table
    end
    local function captureLayoutMenu(fm)
        for index, tab in ipairs(fm.menu.tab_item_table) do
            for _, item in ipairs(tab) do
                if item.id == "kindle_library_layout" then
                    fm.menu:onShowMenu(index)
                    local menu = fm.menu.menu_container[1]
                    menu:onMenuSelect(item)
                    assert(menu.item_table == item.sub_item_table)
                    shot("library-layout-menu")
                    menu:closeMenu()
                    return
                end
            end
        end
        error("File browser settings tab not found")
    end
    local function checkHistory(fm, file)
        fm.history:onShowHist()
        local history = fm.history.booklist_menu
        local entry
        for _, item in ipairs(history.item_table) do
            if item.file == file then entry = item break end
        end
        assert(entry and entry.select_enabled ~= false, "The opened book is missing from reading history")
        shot("library-history")
        history:onMenuSelect(entry)
        UIManager:_checkTasks()
        local opened = assert(ReaderUI.instance, "History did not open the book")
        assert(opened.document.file == file)
        opened:onHome()
        return assert(FileManager.instance, "Returning from History did not restore the library")
    end
    local function tapRestartPrompt(prompt, id)
        local button = assert(prompt:getButtonById(id))
        assert(button.dimen.h >= require("kindle_action_layout").target() and not button.did_truncation_tweaks,
            "Invalid library restart target: " .. button.text)
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "tap",
            time = time.now(),
            pos = Geom:new{ x = button.dimen.x + math.floor(button.dimen.w / 2), y = button.dimen.y + 2 },
        }))
    end
    local function confirmLayoutRestart(fm, mode, stage)
        mode.callback()
        local prompt = assert(UIManager:getTopmostVisibleWidget())
        assert(prompt ~= fm and mode.text_func():find("After restart", 1, true))
        shot(stage)
        tapRestartPrompt(prompt, "restart")
        assert(UIManager._exit_code == 85, "Restart button did not exit KOReader for restart")
    end

    local ok, err = xpcall(function()
        local read_file = reader.document.file
        reader:onHome()
        local fm = assert(FileManager.instance)
        local modes = layoutMenu(fm)
        local layout = os.getenv("KINDLE_LIBRARY_LAYOUT") or "simpleui"
        local simple, standard, list, grid = unpack(modes)
        assert(#modes == 4 and standard.text_func():find("Standard KOReader", 1, true))
        assert(list.text == "List" and grid.text == "Grid")
        local browser = assert(PluginLoader:getPluginInstance("coverbrowser"))
        assert(not browser.path:find("projecttitle", 1, true))
        if layout == "switch" then
            local flags = G_reader_settings:readSetting("plugins_disabled")
            if switch_stage == "choose-standard" then
                assert(checkSimpleUI() == fm and simple.checked_func())
                confirmLayoutRestart(fm, standard, switch_stage)
            elseif switch_stage == "choose-simpleui" then
                assert(standard.checked_func() and not fm._simpleui_plugin
                    and not flags.coverbrowser and flags.simpleui)
                confirmLayoutRestart(fm, simple, switch_stage)
            else
                assert(switch_stage == "verify-simpleui")
                assert(checkSimpleUI() == fm and simple.checked_func())
                assert(not flags.coverbrowser and not flags.simpleui)
                assert(checkHistory(fm, read_file) == checkSimpleUI())
                shot("library-restart-complete")
            end
            return
        end
        if layout == "standard" or layout == "legacy-manual" then
            local flags = G_reader_settings:readSetting("plugins_disabled")
            assert(not fm._simpleui_plugin and standard.text_func() == "Standard KOReader · Active now")
            assert(not flags.coverbrowser
                and not G_reader_settings:has("kindle_library_stock_coverbrowser_disabled"),
                "Old Project: Title settings did not restore CoverBrowser")
            if layout == "legacy-manual" then
                assert(not flags.projecttitle and G_reader_settings:isTrue("kindle_library_legacy_projecttitle_migrated"))
                local data = require("datastorage"):getDataDir()
                local old_plugin = assert(io.open(data .. "/plugins/projecttitle.koplugin/main.lua", "rb"))
                old_plugin:close()
                flags.coverbrowser = true
                local discovered = PluginLoader:_discover()
                local stock_disabled
                for _, plugin in ipairs(discovered) do
                    assert(plugin.name ~= "projecttitle.koplugin", "The retired plugin is still discoverable")
                    if plugin.name == "coverbrowser.koplugin" then stock_disabled = plugin.disabled end
                end
                assert(stock_disabled and flags.coverbrowser, "Migration overrode a later CoverBrowser preference")
                flags.coverbrowser = nil
            else
                assert(flags.projecttitle)
            end
            G_reader_settings:makeTrue("reverse_collate")
            grid.callback()
            assert(grid.checked_func())
            shot("library-selected-layout")
            fm = checkHistory(fm, read_file)
            local _, active, _, current_grid = unpack(layoutMenu(fm))
            assert(active.checked_func() and current_grid.checked_func()
                and G_reader_settings:isTrue("reverse_collate"), "Returning changed library preferences")
            shot("library-return-from-history")
            return
        end
        checkSimpleUI()
        assert(simple.text_func() == "Simple UI · Active now" and simple.checked_func())
        grid.callback()
        assert(grid.checked_func() and not list.checked_func())
        list.callback()
        assert(list.checked_func() and not grid.checked_func())
        assert(checkSimpleUI() == fm)
        shot("simple-ui-active")
        captureLayoutMenu(fm)
        local manager = require("bookinfomanager")
        browser:setDisplayMode("mosaic_text")
        assert(grid.checked_func())
        grid.callback()
        shot("library-reselect-grid")
        local display = assert(io.open(output .. "/library-reselect-grid.txt", "w"))
        display:write(manager:getSetting("filemanager_display_mode"), "\n")
        display:close()
        assert(manager:getSetting("filemanager_display_mode") == "mosaic_text",
            "Re-selecting Grid reset the current text mosaic")
        browser:setDisplayMode(nil)
        assert(list.checked_func())
        list.callback()
        assert(not manager:getSetting("filemanager_display_mode"), "Re-selecting List reset the Classic file view")
        browser:setDisplayMode("list_image_meta")
        local chooser_before_reinit = fm.file_chooser
        fm:reinit(directory, filename)
        assert(fm.file_chooser ~= chooser_before_reinit, "Reinit fixture did not build a new chooser")
        local library_uses_live_chooser = util.arrayReferences(fm[1], fm.file_chooser)
        local bottombar = require("sui_bottombar")
        local replaceBar = bottombar.replaceBar
        local replacements = 0
        bottombar.replaceBar = function(...)
            replacements = replacements + 1
            return replaceBar(...)
        end
        local closed, close_error = pcall(fm.onCloseAllMenus, fm)
        bottombar.replaceBar = replaceBar
        assert(closed, close_error)
        assert(replacements == 1, "Simple UI replaced its bar " .. replacements
            .. " times for one menu close after reinit")

        standard.callback()
        assert(standard.text_func() == "Standard KOReader · After restart")
        assert(simple.text_func() == "Simple UI · Active now" and simple.checked_func())
        local pending = G_reader_settings:readSetting("plugins_disabled")
        assert(pending.simpleui and not pending.coverbrowser,
            "Choosing Standard KOReader changed the CoverBrowser preference")
        local restart_prompt = UIManager:getTopmostVisibleWidget()
        if restart_prompt ~= fm then
            shot("simple-ui-pending")
            tapRestartPrompt(restart_prompt, "later")
            assert(not UIManager:isWidgetShown(restart_prompt) and UIManager._exit_code ~= 85
                and standard.text_func():find("After restart", 1, true),
                "Later must dismiss the dialog and leave the chosen layout pending")
        end
        simple.callback()
        assert(standard.text_func() == "Standard KOReader")
        local restored = G_reader_settings:readSetting("plugins_disabled")
        assert(not restored.simpleui and not restored.coverbrowser,
            "Returning to Simple UI did not restore the browser setting")
        assert(checkSimpleUI() == fm)

        assert(loadfile(scenarioDir .. "locked-document.lua")){
            basename = basename, checkHistory = checkHistory, checkSimpleUI = checkSimpleUI,
            filename = filename, layoutMenu = layoutMenu, screen = screen, shot = shot,
        }(fm, read_file, library_uses_live_chooser)
    end, debug.traceback)
    if not ok or (switch_stage ~= "choose-standard" and switch_stage ~= "choose-simpleui") then
        finish(ok, err)
    end
end
