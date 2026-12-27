local scenarioDir = assert(os.getenv("KINDLE_UI_DIR")) .. "/acceptance/platform/"
local UI = require("ui/uimanager")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local time = require("ui/time")
local FM = require("apps/filemanager/filemanager")
local loader = require("pluginloader")
local dbg = require("dbg")

local reading, keyboards = dofile(scenarioDir .. "reader.lua")
local function tap(x, y)
    UI:sendEvent(Event:new("Gesture", { ges = "tap", time = time.now(), pos = Geom:new{x=x, y=y} }))
end

local function findBook(widget, file)
    if widget.entry and (widget.entry.path == file or widget.entry.file == file) then return widget end
    for _, child in ipairs(widget) do
        if type(child) == "table" then
            local found = findBook(child, file)
            if found then return found end
        end
    end
end

-- Observe actual gesture dispatch without opening another reader between taps.
local function edges(menu, file)
    UI:forceRePaint()
    local book = assert(findBook(menu.item_group, file), file)
    local d = assert(book.dimen)
    local original, hits = rawget(menu, "onMenuSelect"), 0
    menu.onMenuSelect = function(_, entry)
        assert(entry == book.entry)
        hits = hits + 1
    end
    local ok, err = xpcall(function()
        local x, y = math.floor(d.w/2), math.floor(d.h/2)
        for i, p in ipairs({{2, y}, {d.w-3, y}, {x, 2}, {x, d.h-3}}) do
            tap(d.x + p[1], d.y + p[2])
            assert(hits == i, "Missed book edge " .. i .. " " .. tostring(d) .. " " .. menu.name)
        end
    end, debug.traceback)
    menu.onMenuSelect = original
    assert(ok, err)
    return table.concat({hits, d.x, d.y, d.w, d.h}, "/")
end

local function modes(probe, fm, file, opened, prefix)
    local browser = assert(loader:getPluginInstance("coverbrowser"))
    local manager = require("bookinfomanager")
    assert(#browser.modes == 6)
    for _, choice in ipairs(browser.modes) do
        local mode = choice[2]
        local key = prefix .. "-" .. (mode or "classic"):gsub("_", "-")
        browser:setDisplayMode(mode)
        browser.setupWidgetDisplayMode("history", mode)
        assert((manager:getSetting("filemanager_display_mode") or nil) == mode)
        probe("reader.library/simple-standard-and-layout-picker", key, edges(fm.file_chooser, file))
        fm.history:onShowHist()
        local history = assert(fm.history.booklist_menu)
        assert((manager:getSetting("history_display_mode") or nil) == mode)
        probe("reader.library/simple-standard-and-layout-picker", key .. "-history", edges(history, opened))
        if prefix == "standard" and not mode then
            local row = assert(findBook(history.item_group, opened))
            local button = history.title_bar.left_button
            local corner = Geom:new{x=row.dimen.x+2, y=row.dimen.y+2}
            local gesture = {ges="tap", pos=corner}
            local over = button.ges_events.TapIconButton[1]:match(gesture)
            assert(row.ges_events.TapSelect[1]:match(gesture))
            local left, select = history.onLeftButtonTap, rawget(history, "onMenuSelect")
            local target
            history.onLeftButtonTap = function() target = "title" end
            history.onMenuSelect = function(_, entry) assert(entry == row.entry) target = "row" end
            local ok, err = pcall(tap, corner.x, corner.y)
            history.onLeftButtonTap, history.onMenuSelect = left, select
            assert(ok, err)
            -- TitleBar extends the icon's tap range below its visible bounds.
            if require("device").screen:getWidth() == 600 then assert(over) end
            assert(target == (over and "title" or "row"))
            probe("reader.library/simple-standard-and-layout-picker", "history-corner",
                table.concat({target, tostring(row.dimen), tostring(button.dimen)}, "/"))
        end
        history.close_callback()
        assert(not UI:isWidgetShown(history))
    end
end

local function clock(probe, advance)
    local HS = require("sui_homescreen")
    local function timer()
        local tick
        for _, task in ipairs(UI._task_queue) do
            if debug.getinfo(task.action, "S").source:match("module_clock%.lua$") then
                assert(not tick)
                tick = task.action
            end
        end
        return tick
    end
    HS.show()
    local hs = assert(HS._instance)
    UI:forceRePaint()
    local tick = assert(timer())
    local body, index = hs._clock_body_ref, assert(hs._clock_body_idx)
    local function widget() return hs._clock_is_wrapped and body[index][1] or body[index] end
    local before = widget()
    probe("reader.library/simple-standard-and-layout-picker", "clock-visible", before.dimen.w)
    UI:unschedule(tick)
    advance()
    tick()
    assert(timer() == tick and widget() ~= before)
    UI:close(hs)
    UI:forceRePaint()
    assert(not HS._instance and not timer())
    probe("reader.library/simple-standard-and-layout-picker", "clock-dismissed", UI:isWidgetShown(hs) or false)
    local verbose = dbg.v
    dbg.v = function(self, msg, ...)
        assert(msg ~= "triggering refresh", "Closed clock requested a refresh")
        return verbose(self, msg, ...)
    end
    advance()
    tick()
    UI:forceRePaint()
    dbg.v = verbose
    assert(not HS._instance and not timer())
    probe("reader.library/simple-standard-and-layout-picker", "clock-stale", timer() ~= nil)
end

-- The bundled SimpleUI catches exceptions inside init. Interrupt immediately
-- after installing the FileManager hook, then repeat through the real loader.
local retryLayout, retryWidgets = dofile(scenarioDir .. "reload.lua")
local function library(reader, probe, advance, repair)
    local opened = reader.document.file
    local readerPlugin = assert(reader.simpleui)
    local dir = require("datastorage"):getDataDir() .. "/Books"
    assert(require("libs/libkoreader-lfs").mkdir(dir))
    local file = dir .. "/Reader.txt"
    assert(require("ffi/util").copyFile(opened, file) == nil)
    G_reader_settings:saveSetting("home_dir", dir)
    G_reader_settings:saveSetting("navbar_homescreen_module_order", {"clock", "__page_break__"})
    G_reader_settings:saveSetting("navbar_homescreen_clock_enabled", true)
    reader:onHome()
    local fm = assert(FM.instance)
    local plugin = assert(fm._simpleui_plugin)
    fm:reinit(dir, file)
    clock(probe, advance)
    modes(probe, fm, file, opened, "simple")
    fm.menu:setUpdateItemTable()
    for i, tab in ipairs(fm.menu.tab_item_table) do
        for _, item in ipairs(tab) do
            if item.id == "kindle_library_layout" then
                fm.menu:onShowMenu(i)
                local menu = fm.menu.menu_container[1]
                menu:onMenuSelect(item)
                local options = item.sub_item_table
                assert(menu.item_table == options and #options == 4 and options[1].checked_func())
                probe("reader.library/simple-standard-and-layout-picker", "layout-picker", options[1].text_func())
                options[2].callback(menu)
                local dialog = assert(UI:getTopmostVisibleWidget())
                assert(dialog:getButtonById("restart") and options[2].text_func():find("After restart"))
                probe("reader.library/simple-standard-and-layout-picker", "layout-restart", options[2].text_func())
                local d = dialog:getButtonById("later").dimen
                tap(d.x + 2, d.y + 2)
                assert(not UI:isWidgetShown(dialog) and not fm._library_restart)
                menu:closeMenu()
                fm:onClose()
                if os.getenv("KINDLE_ACCEPT_SIDE") == "base" then
                    -- The released plugin leaves both layers installed on close.
                    require("sui_patches").teardownAll(plugin)
                    require("sui_patches").teardownAll(readerPlugin)
                end
                -- The candidate must enter the standard library after normal close alone.
                assert(G_reader_settings:readSetting("plugins_disabled").simpleui)
                -- Keep the already initialized CoverBrowser class and its method originals.
                local simple
                for index, module in ipairs(loader.enabled_plugins) do
                    if module.name == "simpleui" then simple = table.remove(loader.enabled_plugins, index) break end
                end
                FM:showFiles(dir, file)
                local standard = assert(FM.instance)
                assert(not standard._simpleui_plugin and not standard._navbar_container)
                assert(standard.file_chooser.dimen.h == require("device").screen:getHeight(),
                    "Standard chooser still reserves space for Simple UI")
                modes(probe, standard, file, opened, "standard")
                retryLayout(assert(simple), standard, repair)
                retryWidgets(simple, standard, repair)
                return
            end
        end
    end
    error("Missing layout picker")
end

return function(reader, point, probe, finish, repair)
    local now, date, verbose = os.time, os.date, dbg.v
    local instant = now{year=2025, month=10, day=7, hour=13, min=37, sec=59}
    os.time = function(t) return t and now(t) or instant end
    os.date = function(fmt, t) return date(fmt, t or instant) end
    local ok, err = xpcall(function()
        reading(reader, probe)
        keyboards(probe)
        library(reader, probe, function() instant = instant + 60 end, repair)
    end, debug.traceback)
    os.time, os.date, dbg.v = now, date, verbose
    require("gettext").changeLang("C")
    finish(ok, err)
end
