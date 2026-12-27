local Event = require("ui/event")
local UI = require("ui/uimanager")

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

return reading, keyboards
