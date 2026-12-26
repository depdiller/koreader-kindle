local UI = require("ui/uimanager")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local time = require("ui/time")
local FM = require("apps/filemanager/filemanager")
local loader = require("pluginloader")
local dbg = require("dbg")

local function reading(reader, probe)
    assert(UI:getTopmostVisibleWidget() == reader)
    probe("reader.first-book-and-native-shell/open-resume-and-first-render", "reader-page", reader.document:getPageCount())
    reader.menu:onShowMenu(1)
    local menu = reader.menu.menu_container[1]
    for i, tab in ipairs(menu.tab_item_table) do
        if not tab.callback then
            menu:switchMenuTab(i)
            assert(menu.cur_tab == i and #menu.item_table > 0)
            for page = 1, menu.page_num do
                if page > 1 then menu:onNextPage() end
                assert(menu.page == page and menu.item_table == tab)
                probe("reader.first-book-and-native-shell/reading-bars-and-bookmarks-reference",
                    "reader-top-" .. i .. "-page-" .. page, #menu.item_table)
            end
        end
    end
    reader.menu:onCloseReaderMenu()
    reader.config:onShowConfigMenu()
    local config = assert(reader.config.config_dialog)
    for i, panel in ipairs(config.config_options) do
        config:onShowConfigPanel(i)
        assert(config.panel_index == i and #panel.options > 0)
        probe("reader.first-book-and-native-shell/reading-bars-and-bookmarks-reference", "reader-bottom-" .. i, #panel.options)
    end
    reader.config:onCloseConfigMenu()
    reader:handleEvent(Event:new("ShowSkimtoDialog"))
    local skim = UI:getTopmostVisibleWidget()
    assert(skim and skim ~= reader)
    probe("reader.first-book-and-native-shell/reading-bars-and-bookmarks-reference", "reader-skim", UI:isWidgetShown(skim))
    UI:close(skim)
    reader.bookmark:onToggleBookmark()
    reader.bookmark:onShowBookmark()
    local bookmarks = assert(reader.bookmark.bookmark_menu)
    assert(UI:getTopmostVisibleWidget() == bookmarks and #bookmarks[1].item_table > 0)
    probe("reader.first-book-and-native-shell/reading-bars-and-bookmarks-reference", "reader-bookmarks", #bookmarks[1].item_table)
    UI:close(bookmarks)
    reader.bookmark:onToggleBookmark()
    reader.toc:onShowToc()
    local toc = assert(reader.toc.toc_menu)
    assert(UI:isWidgetShown(toc.show_parent))
    probe("reader.first-book-and-native-shell/open-resume-and-first-render", "reader-toc", #toc.item_table)
    toc.close_callback()
    local handmade = reader.handmade
    assert(not handmade:isHandmadeTocEnabled())
    handmade:onToggleHandmadeToc()
    handmade:addOrEditPageTocItem(1, nil, {text="Anchorage", pos0=reader.document:getPageXPointer(1)}, true)
    reader.toc:onShowToc()
    toc = assert(reader.toc.toc_menu)
    assert(#toc.item_table == 1 and toc.item_table[1].title == "Anchorage")
    probe("reader.first-book-and-native-shell/open-resume-and-first-render", "reader-chapter", toc.item_table[1].title)
    toc.close_callback()
    reader:handleEvent(Event:new("ShowBookMap"))
    local map = UI:getTopmostVisibleWidget()
    assert(map ~= reader and map.ui == reader)
    probe("reader.first-book-and-native-shell/open-resume-and-first-render", "reader-book-map", UI:isWidgetShown(map))
    -- The book map restores the reader and its footer in its own close handler.
    map:onClose()
    handmade:onToggleHandmadeToc()
    UI:forceRePaint()
    assert(UI:getTopmostVisibleWidget() == reader and not UI:isWidgetShown(map))
end

local function keyboards(probe)
    local translate = require("gettext")
    local InputDialog = require("ui/widget/inputdialog")
    assert(G_reader_settings:isTrue("kindle_english_ui_migrated") and translate("Close") == "Close")
    for _, lang in ipairs({"C", "ru"}) do
        translate.changeLang(lang)
        local title = translate("Search")
        assert((title == "Search") == (lang == "C"), title)
        local dialog = InputDialog:new{ title = title, input = "Reader • Книга",
            buttons = {{{ text = translate("Close") }}} }
        UI:show(dialog)
        dialog:onShowKeyboard()
        for _, layout in ipairs({"ru", "en"}) do
            local kb = dialog._input_widget.keyboard
            kb:setKeyboardLayout(layout)
            assert(kb:isVisible() and kb:getKeyboardLayout() == layout)
            probe("reader.first-book-and-native-shell/legacy-russian-ui-and-keyboard",
                "keyboard-" .. lang:lower() .. "-" .. layout, title .. "/" .. kb:getKeyboardLayout())
        end
        UI:close(dialog)
        UI:forceRePaint()
    end
    translate.changeLang("C")
end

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
local function retryLayout(module, fm, repair)
    local patches = require("sui_patches")
    local initial, nextPatch = FM.setupLayout, patches.patchStartWithMenu
    local gestures, install = FM.initGesListener, patches.installAll
    local interrupted = false
    patches.patchStartWithMenu = function()
        interrupted = true
        error("platform fixture interrupted SimpleUI after patchFileManagerClass")
    end
    local called, ok, partial = pcall(loader.createPluginInstance, loader, module, {ui=fm})
    patches.patchStartWithMenu = nextPatch
    assert(called and ok and interrupted and partial._orig_fm_setup == initial)
    assert(patches.installAll == install)
    local failed, listener = FM.setupLayout, FM.initGesListener
    local success, retry = loader:createPluginInstance(module, {ui=fm})
    assert(success and retry._orig_fm_setup == initial and FM.setupLayout ~= failed
        and FM.setupLayout ~= initial, "Retry stacked a partial layout wrapper")
    assert(FM.initGesListener ~= gestures and FM.initGesListener ~= listener)
    local result = ("layout-retained=%s gesture-retained=%s retry-stacked=%s"):format(
        tostring(failed ~= initial), tostring(listener ~= gestures), tostring(retry._orig_initGesListener ~= gestures))
    if os.getenv("KINDLE_ACCEPT_SIDE") == "base" then
        assert(listener ~= gestures and retry._orig_initGesListener == listener and failed ~= initial, result)
    else
        assert(failed == initial and listener == gestures and retry._orig_initGesListener == gestures, result)
    end
    repair("simpleui-retry", result)
    patches.teardownAll(retry)
    assert(FM.setupLayout == initial and FM.initGesListener == listener)
end

-- Interrupt after the list and both global UIManager hooks have been replaced.
local function retryWidgets(module, fm, repair)
    local patches, books = require("sui_patches"), require("ui/widget/booklist")
    local show, close, new = UI.show, UI.close, books.new
    local install, nextPatch = patches.installAll, patches.patchMenuInitForPagination
    local interrupted = false
    patches.patchMenuInitForPagination = function()
        interrupted = UI.show ~= show and UI.close ~= close and books.new ~= new
        error("platform fixture interrupted SimpleUI after patchUIManagerClose")
    end
    local called, ok, partial = pcall(loader.createPluginInstance, loader, module, {ui=fm})
    patches.patchMenuInitForPagination = nextPatch
    assert(called and ok and interrupted and patches.installAll == install)
    local failedShow, failedClose, failedNew = UI.show, UI.close, books.new
    local success, retry = loader:createPluginInstance(module, {ui=fm})
    assert(success and retry._orig_uimanager_show == failedShow
        and retry._orig_uimanager_close == failedClose and retry._orig_booklist_new == failedNew)
    assert(UI.show ~= failedShow and UI.close ~= failedClose and books.new ~= failedNew)
    local stacked = retry._orig_uimanager_show ~= show and retry._orig_uimanager_close ~= close
        and retry._orig_booklist_new ~= new
    local result = ("show-retained=%s close-retained=%s booklist-retained=%s retry-stacked=%s"):format(
        tostring(failedShow ~= show), tostring(failedClose ~= close), tostring(failedNew ~= new), tostring(stacked))
    local base = os.getenv("KINDLE_ACCEPT_SIDE") == "base"
    assert((failedShow ~= show) == base and (failedClose ~= close) == base and (failedNew ~= new) == base, result)
    patches.teardownAll(retry)
    assert(UI.show == failedShow and UI.close == failedClose and books.new == failedNew)
    repair("simpleui-late", result)
    if base then patches.teardownAll(partial) end
    assert(UI.show == show and UI.close == close and books.new == new)
end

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
                require("sui_patches").teardownAll(plugin)
                require("sui_patches").teardownAll(readerPlugin)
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
