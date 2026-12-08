local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local mode = assert(os.getenv("KINDLE_MENU_DESIGN"))
local baseline = os.getenv("KINDLE_DESIGN_BASELINE") == "1"
local rare_baseline = baseline or os.getenv("KINDLE_RARE_MENU_BASELINE") == "1"
local screen = Device.screen

local function shot(name)
    UIManager:forceRePaint()
    screen:shot(output .. "/" .. name .. ".png")
end

local function tap(button)
    local box = button.dimen
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "tap", time = time.now(),
        pos = Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + 2 },
    }))
end

local function label(item)
    return item.text_func and item.text_func() or item.text or ""
end

local function choose(menu, name)
    for _, item in ipairs(menu.item_table) do
        if label(item):find(name, 1, true) then
            menu:onMenuSelect(item)
            return
        end
    end
    error("Could not find " .. name)
end

local function captureSection(menu, file, first, second, layout)
    local from, to
    for position, item in ipairs(menu.item_table) do
        if first and label(item):find(first, 1, true) then from = position end
        if label(item):find(second, 1, true) then to = position end
    end
    if not first and to then
        from = to - 1
        if not menu.item_table[from].callback then from = from - 1 end
    end
    assert(from and to and from < to)
    if not baseline then
        assert(to == from + 1 and menu.item_table[from].separator == true, "Missing section boundary in " .. file)
    end
    local page = math.ceil(from / menu.perpage)
    menu:onGotoPage(page)
    layout:write(string.format("%s\t%d\t%d\t%d\t%d\t%s\n", file,
        #menu.item_table, from, to, menu.perpage, tostring(menu.item_table[from].separator == true)))
    shot(file)
    if page < math.ceil(#menu.item_table / menu.perpage) then
        menu:onNextPage()
        shot(file .. "-continued")
    end
end

local function captureDialog(file, open, layout)
    open()
    local dialog = assert(UIManager:getTopmostVisibleWidget())
    local rows = assert(dialog.buttons, "Expected ButtonDialog")
    local visual_only = 0
    for _, row in ipairs(rows) do
        for _, button in ipairs(row) do
            if button.enabled == false and button.text
                    and (button.text:find("────", 1, true) or button.text:find("━━━━", 1, true)) then
                visual_only = visual_only + 1
            end
        end
    end
    shot(file)
    if not baseline then assert(visual_only == 0, "Fake separator in " .. file) end
    layout:write(string.format("%s\t%d\t%d\n", file, #rows, visual_only))
    dialog:onClose()
end

local function pickButton(dialog, text)
    for _, row in ipairs(dialog.buttontable.buttons_layout) do
        for _, button in ipairs(row) do
            if button.text == text then
                tap(button)
                return
            end
        end
    end
    error("Could not find button " .. text)
end

local function capturePanelManagers(plugin)
    plugin:onKOAssistantQuickActions()
    local function openManager(text)
        local panel = UIManager:getTopmostVisibleWidget()
        UIManager:forceRePaint()
        tap(panel.title_bar.left_button)
        local chooser = UIManager:getTopmostVisibleWidget()
        UIManager:forceRePaint()
        pickButton(chooser, text)
        local manager = UIManager:getTopmostVisibleWidget()
        assert(manager.item_table and manager ~= chooser)
        return manager
    end
    local actions = openManager("Panel Actions")
    shot("panel-actions-manager")
    actions:onClose()
    local utilities = openManager("Panel Utilities")
    shot("panel-utilities-manager")
    local original_order = plugin.action_service:getQaUtilitiesOrder()[1]
    local first = assert(utilities.item_table[2])
    assert(first.util_id == original_order)
    utilities:onMenuHold(first)
    local move = UIManager:getTopmostVisibleWidget()
    shot("panel-utilities-move")
    local arrows = move.buttontable.buttons_layout[1]
    local target = require("kindle_action_layout").target()
    assert(not arrows[1].enabled and arrows[2].enabled)
    if not baseline then
        for _, button in ipairs(arrows) do
            assert(button.dimen.w >= target and button.dimen.h >= target, "Small reorder target")
        end
    end
    tap(arrows[2])
    local moved = UIManager:getTopmostVisibleWidget()
    shot("panel-utilities-moved")
    assert(plugin.action_service:getQaUtilitiesOrder()[2] == original_order, "Utility order did not change")
    moved:onClose()
    tap(utilities.title_bar.left_button)
    local settings = UIManager:getTopmostVisibleWidget()
    shot("panel-utilities-options")
    if not rare_baseline then
        local box = settings.movable[1].dimen
        local icon = utilities.title_bar.left_button.image.dimen
        assert(box.x == icon.x and box.y == icon.y + icon.h, "Utility options are detached from their icon")
        assert(box.y + box.h <= screen:getHeight(), "Utility options overflow the viewport")
    end
    pickButton(settings, "Reset to defaults")
    if not rare_baseline then
        assert(not utilities._assistant_submenu and not UIManager:isWidgetShown(settings),
            "Panel Utilities retained its dropdown")
    end
    local reset = UIManager:getTopmostVisibleWidget()
    assert(reset.text:find("Reset QA", 1, true))
    shot("panel-utilities-reset")
    reset:onClose()
    assert(plugin.action_service:getQaUtilitiesOrder()[2] == original_order, "Closing reset changed order")
    utilities:onClose()
    UIManager:getTopmostVisibleWidget():onClose()

    plugin:onKOAssistantAISettings()
    local sort = openManager("Sort Items")
    shot("panel-settings-manager")
    sort:onClose()
    UIManager:getTopmostVisibleWidget():onClose()
end

local function captureLongChatOptions(reader)
    local history = require("koassistant_chat_history_manager"):new()
    local browser = require("koassistant_chat_history_dialog")
    local path = reader.document.file
    local title = ("Northern Harbour navigation records and chart corrections "):rep(32) .. "Draft"
    local id = "long-title"
    assert(history:saveChatToDocSettings(reader, {
        id = id, document_path = path, title = title, timestamp = 1760000000,
        messages = { { role = "user", content = "Hello" } }, model = "Test model",
    }))
    browser:showChatsForDocument(reader, { path = path, title = "test-book" }, history, { features = {} })
    local menu = assert(browser.current_menu)
    if not rare_baseline then
        UIManager:forceRePaint()
        tap(menu.title_bar.left_button)
        local dropdown = assert(menu._assistant_submenu)
        UIManager:forceRePaint()
        shot("chat-history-title-menu")
        local icon = menu.title_bar.left_button.image.dimen
        assert(dropdown.dimen.x == icon.x and dropdown.dimen.y == icon.y + icon.h,
            "Chat History options are detached from their icon")
        UIManager:close(menu)
        assert(not UIManager:isWidgetShown(dropdown) and not browser.current_options_dialog,
            "Closing Chat History retained its dropdown")
        browser:showChatsForDocument(reader, { path = path, title = "test-book" }, history, { features = {} })
        menu = assert(browser.current_menu)
    end
    menu:onMenuSelect(assert(menu.item_table[1]))
    local options = assert(browser.current_options_dialog)
    shot("chat-options-long-title")
    if rare_baseline then
        browser:closeAllDialogs()
        return
    end
    assert(options.movable[1].dimen.h <= screen:getHeight(), "Chat options overflow the viewport")
    pickButton(options, "Rename")
    local editor = UIManager:getTopmostVisibleWidget()
    assert(editor:getInputText() == title, "Rename must preserve the complete chat title")
    UIManager:close(editor)
    menu:onMenuSelect(assert(menu.item_table[1]))
    options = assert(browser.current_options_dialog)
    if options.cropping_widget then options.cropping_widget:scrollToRatio(0, 1) end
    UIManager:forceRePaint()
    pickButton(options, "Close")
    assert(not UIManager:isWidgetShown(options), "The last action in Chat options is unreachable")
    browser:closeAllDialogs()
    assert(history:getChatByIdFromDocSettings(reader, id).title == title, "Opening the options changed the saved title")
end

local function captureSearchTerms(reader)
    local Cache = require("koassistant_action_cache")
    local Browser = require("koassistant_xray_browser")
    local path = reader.document.file
    local seed = ("Northern Harbour Observatory records "):rep(14)
    local west, east = seed .. "West", seed .. "East"
    local item = { name = "Harbour Observatory", aliases = { west, east, "Observatory" } }
    local browser = setmetatable({ metadata = { book_file = path }, ui = reader }, { __index = Browser })
    local saved = Cache.getUserAliases(path)
    local fixture = { [item.name] = { add = { west, east, "Observatory" } } }
    assert(Cache.setUserAliases(path, fixture))
    local function openTerms()
        browser:showItemDetail(item, "characters", item.name)
        UIManager:forceRePaint()
        pickButton({ buttontable = browser._detail_viewer.button_table }, "Edit Search Terms")
        return assert(browser._edit_dialog or browser._detail_viewer._assistant_submenu)
    end
    local function openConfirmation(dialog)
        UIManager:forceRePaint()
        tap(dialog.buttontable.buttons_layout[1][1])
        local confirmation = assert(dialog._assistant_submenu)
        assert(confirmation.text == west, "The complete term must be available before removal")
        return confirmation
    end
    local dialog = openTerms()
    shot("xray-search-terms")
    if not rare_baseline then
        local confirmation = openConfirmation(dialog)
        confirmation.scroll_text_w:scrollToBottom()
        shot("xray-search-term-confirm")
        pickButton({ buttontable = confirmation.button_table }, "Cancel")
        assert(item.aliases[1] == west, "Cancelling changed the terms")
        confirmation = openConfirmation(dialog)
        local viewer = browser._detail_viewer
        viewer:dismissContextMenus()
        assert(UIManager:isWidgetShown(viewer) and not UIManager:isWidgetShown(dialog)
            and not UIManager:isWidgetShown(confirmation), "Viewport change left an X-Ray action open")
        UIManager:close(viewer)

        local ownership = package.loaded.kindle_dialog_ownership
        package.loaded.kindle_dialog_ownership = nil
        local ok, err = xpcall(function()
            dialog = openTerms()
            confirmation = openConfirmation(dialog)
            UIManager:forceRePaint()
            pickButton({ buttontable = confirmation.button_table }, "Remove")
            assert(not UIManager:isWidgetShown(dialog) and not UIManager:isWidgetShown(confirmation),
                "Term confirmation remained open in standalone KOAssistant")
            assert(item.aliases[1] == east and item.aliases[2] == "Observatory")
            assert(Cache.getUserAliases(path)[item.name].add[1] == east)
            dialog = assert(browser._detail_viewer._assistant_submenu)
            UIManager:forceRePaint()
            tap(dialog.buttontable.buttons_layout[2][1])
            assert(#item.aliases == 1 and item.aliases[1] == east, "Short terms should remain directly actionable")
            dialog = assert(browser._detail_viewer._assistant_submenu)
            UIManager:close(browser._detail_viewer)
            assert(not UIManager:isWidgetShown(dialog), "Closing X-Ray left Search Terms open")
        end, debug.traceback)
        package.loaded.kindle_dialog_ownership = ownership
        assert(ok, err)
    else
        UIManager:close(dialog)
        UIManager:close(browser._detail_viewer)
    end
    assert(Cache.setUserAliases(path, saved))
end

local function project(reader)
    reader.menu:onShowMenu(4)
    local menu = reader.menu.menu_container[1]
    choose(menu, "KOAssistant")
    shot("assistant-settings")
    choose(menu, "Privacy & Data")
    shot("privacy-data")
    menu:backToUpperMenu()
    local layout = assert(io.open(output .. "/sections.tsv", "w"))
    layout:write("section\titems\tbefore\tafter\tper_page\tnative_separator\n")
    choose(menu, "Display Settings")
    choose(menu, "Rendering")
    captureSection(menu, "rendering", "Plain Text Options", "Text Mode for Dictionary", layout)
    menu:backToUpperMenu()
    menu:backToUpperMenu()
    choose(menu, "KOReader Integration")
    captureSection(menu, "integration", "Show in Gesture Menu", "Recap Reminder", layout)
    menu:backToUpperMenu()
    choose(menu, "Provider:")
    captureSection(menu, "provider", nil, "Quick setup: Local provider", layout)
    choose(menu, "Quick setup: Local provider")
    local presets = assert(UIManager:getTopmostVisibleWidget())
    assert(presets.title == "Select local provider")
    shot("local-provider-picker")
    if not baseline then
        local hint = assert(presets._added_widgets and presets._added_widgets[1], "Missing URL guidance")
        assert(hint.text:find("localhost", 1, true))
        local target = require("kindle_action_layout").target()
        for _, row in ipairs(presets.buttontable.buttons_layout) do
            assert(row[1].dimen.h >= target, "Local provider preset has a small touch target")
        end
    end
    tap(presets.buttontable.buttons_layout[1][1])
    local form
    for widget in UIManager:topdown_widgets_iter() do
        if widget.title == "Add: LM Studio" then form = widget break end
    end
    assert(form and form:getFields()[2] == "http://localhost:1234/v1/chat/completions",
        "The local preset did not open its prefilled URL")
    shot("local-provider-form")
    UIManager:close(form)
    menu:backToUpperMenu()
    choose(menu, "Model:")
    captureSection(menu, "model", nil, "Add custom model", layout)
    layout:close()
    reader.menu:onCloseReaderMenu()

    local plugin = assert(reader.koassistant)
    captureLongChatOptions(reader)
    captureSearchTerms(reader)
    local features = plugin.settings:readSetting("features")
    features.custom_providers = {{ id = "fixture", name = "Fixture Provider" }}
    local backup_manager = require("koassistant_backup_manager")
    local manifest = { contents = { settings = true, config_files = true } }
    local backup = { name = "Fixture Backup", size = 1234 }
    local original_list = backup_manager.listBackups
    backup_manager.listBackups = function() return { backup } end
    local dialogs = assert(io.open(output .. "/dialogs.tsv", "w"))
    dialogs:write("dialog\trows\tpseudo_separators\n")
    captureDialog("custom-providers", function() plugin:showManageCustomProvidersMenu() end, dialogs)
    captureDialog("custom-reset", function() plugin:showCustomResetDialog() end, dialogs)
    captureDialog("create-backup", function() plugin:showCreateBackupDialog() end, dialogs)
    captureDialog("restore-options", function()
        plugin:_showRestoreOptionsDialog(backup_manager, backup, manifest)
    end, dialogs)
    captureDialog("restore-list", function() plugin:showRestoreBackupDialog() end, dialogs)
    captureDialog("backup-list", function() plugin:showBackupListDialog() end, dialogs)
    dialogs:close()
    backup_manager.listBackups = original_list

    local service = plugin.action_service
    local get_actions, get_action = service.getQuickActions, service.getAction
    local names = {
        "Compare the Northern Harbour Observatory records with the Western Atlas",
        "Compare the Northern Harbour Observatory records with the Eastern Atlas",
    }
    service.getQuickActions = function() return { "audit-west", "audit-east" } end
    service.getAction = function(_, context, id)
        assert(context == "book")
        return { id = id, text = id == "audit-west" and names[1] or names[2] }
    end
    plugin:onKOAssistantQuickActions()
    local quick = assert(UIManager:getTopmostVisibleWidget())
    assert(quick.title == "Quick Actions")
    local measurements = assert(io.open(output .. "/quick-actions.tsv", "w"))
    measurements:write("label\twidth\theight\tshrank\twrapped\tfont\n")
    for i, name in ipairs(names) do
        local row = quick.buttontable.buttons_layout[i]
        local button = row[1]
        assert(#row == 1 and button.text == name)
        measurements:write(string.format("%s\t%d\t%d\t%s\t%s\t%d\n", name, button.dimen.w, button.dimen.h,
            tostring(button.did_truncation_tweaks == true), tostring(button.label_widget.vertical_string_list ~= nil),
            button.label_widget.face.orig_size))
        if not baseline then
            assert(not button.did_truncation_tweaks and not button.label_widget.line_with_ellipsis)
            assert(button.label_widget.face.orig_size == 16, "Wrapped Quick Actions must use the panel's label size")
        end
    end
    if not baseline then
        for _, row in ipairs(quick.buttontable.buttons_layout) do
            for _, button in ipairs(row) do
                assert(button.label_widget.face.orig_size == 16 and not button.did_truncation_tweaks,
                    "Quick Actions use different label sizes")
            end
        end
    end
    measurements:close()
    shot("quick-actions-long")
    quick:onClose()
    service.getQuickActions, service.getAction = get_actions, get_action
    capturePanelManagers(plugin)

    local cache = require("koassistant_action_cache")
    local available, refresh = cache.getAvailableArtifactsWithPinned, cache.refreshIndex
    cache.getAvailableArtifactsWithPinned = function()
        return {
            { name = "X-Ray", data = { progress_decimal = 0.65 } },
            { name = "Document Summary", data = {} },
            { name = "Chapter Notes", data = {} },
        }
    end
    cache.refreshIndex = function() end
    local artifact_browser = require("koassistant_artifact_browser")
    local book = reader.document.file
    local book_title = "Fixture book"
    local west = "Northern Harbour Observatory records and navigation notes for the Western Atlas"
    local east = "Northern Harbour Observatory records and navigation notes for the Eastern Atlas"
    local sections = { { key = "a", label = west }, { key = "b", label = east }, { key = "c", label = "Soundings" } }
    local pinned = { { name = west }, { name = east }, { name = "Soundings" } }
    local target = math.ceil(9.6 * (Device:getDeviceScreenDPI() or screen:getDPI()) / 25.4)
    local standard_font_size = require("ui/widget/button").text_font_size
    local controls = assert(io.open(output .. "/artifacts.tsv", "w"))
    controls:write("screen\tlabel\twidth\theight\tfont\twrapped\tshrunk\n")
    local function artifactPicker(name, open)
        open()
        local picker = assert(UIManager:getTopmostVisibleWidget())
        if not baseline and name ~= "artifacts-picker" and name ~= "artifacts-browser-picker" then
            assert(not picker.use_info_style, "Named artifact lists need a visually distinct heading")
        end
        shot(name)
        for _, row in ipairs(assert(picker.buttontable).buttons_layout) do
            local button = row[1]
            local box = button.dimen
            local label_widget = button.label_widget
            local wrapped = label_widget.vertical_string_list ~= nil
            controls:write(string.format("%s\t%s\t%d\t%d\t%d\t%s\t%s\n",
                name, button.text, box.w, box.h, label_widget.face.orig_size,
                tostring(wrapped), tostring(button.did_truncation_tweaks == true)))
            if not baseline then
                assert(box.w >= target and box.h >= target, "Small artifact target: " .. button.text)
                if button.text == west or button.text == east then
                    assert(label_widget.face.orig_size == standard_font_size, "Artifact name must use the standard button font")
                    assert(wrapped and not label_widget.line_with_ellipsis and not button.did_truncation_tweaks,
                        "Artifact name must show its distinguishing suffix at normal size: " .. button.text)
                end
            end
        end
        picker:onClose()
    end
    artifactPicker("artifacts-picker", function() plugin:viewCache() end)
    artifactPicker("artifacts-browser-picker", function() artifact_browser:showArtifactSelector(book, book_title) end)
    local long_book_title = ("Northern Harbour Observatory records and navigation charts "):rep(30)
    for _, action in ipairs({ "selector", "options" }) do
        if action == "selector" then
            artifact_browser:showArtifactSelector(book, long_book_title)
        else
            artifact_browser:showDocumentOptions({ path = book, title = long_book_title })
        end
        local picker = UIManager:getTopmostVisibleWidget()
        shot("artifacts-long-book-" .. action)
        if not rare_baseline then
            assert(picker.movable[1].dimen.h <= screen:getHeight(), "Artifact book title overflow")
            if picker.cropping_widget then picker.cropping_widget:scrollToRatio(0, 1) end
            UIManager:forceRePaint()
            pickButton(picker, "Cancel")
            assert(not UIManager:isWidgetShown(picker), "Artifact book actions are unreachable")
        else
            picker:onClose()
        end
    end
    artifactPicker("artifacts-xray-sections", function()
        artifact_browser:_showSectionXrayGroupPopup(sections, book, book_title, plugin)
    end)
    artifactPicker("artifacts-summary-sections", function()
        artifact_browser:_showSectionGroupPopup(sections, book, book_title, plugin, "summary")
    end)
    artifactPicker("artifacts-wiki", function() artifact_browser:_showWikiGroupPopup(sections, book, plugin, book_title) end)
    artifactPicker("artifacts-pinned", function() artifact_browser:_showPinnedGroupPopup(pinned, book, book_title) end)
    controls:close()
    local showCacheViewer = plugin.showCacheViewer
    local selected
    plugin.showCacheViewer = function(_, entry) selected = entry end
    for i, section in ipairs(sections) do
        artifact_browser:_showSectionGroupPopup(sections, book, book_title, plugin, "summary")
        local picker = UIManager:getTopmostVisibleWidget()
        UIManager:forceRePaint()
        tap(picker.buttontable.buttons_layout[i][1])
        assert(not UIManager:isWidgetShown(picker) and selected.key == section.key,
            "Tapping an artifact opened a different result")
    end
    plugin.showCacheViewer = showCacheViewer
    cache.getAvailableArtifactsWithPinned, cache.refreshIndex = available, refresh

    local closed_artifact
    if not baseline then
        assert(not artifact_browser._cache_selector and not artifact_browser._section_group_dialog
            and not artifact_browser._wiki_group_dialog and not artifact_browser._pinned_group_dialog,
            "The artifact browser retained a closed picker")
        closed_artifact = setmetatable({}, { __mode = "v" })
        local function checkLongArtifactName()
            local section = { key = "long-name", label = (west .. " "):rep(16) }
            closed_artifact.section = section
            artifact_browser:_showSectionXrayGroupPopup({ section }, book, book_title, plugin)
            local picker = UIManager:getTopmostVisibleWidget()
            UIManager:forceRePaint()
            assert(picker.buttontable.buttons_layout[1][1]:onHoldSelectButton())
            local title = UIManager:getTopmostVisibleWidget()
            assert(title ~= picker and title.text == section.label, "Hold did not reveal the full artifact title")
            closed_artifact.picker = picker
            closed_artifact.title = title
            UIManager:close(picker)
            assert(not UIManager:isWidgetShown(title) and not UIManager:isWidgetShown(picker),
                "The full title survived dismissal of its picker")
        end
        checkLongArtifactName()
    end
    return closed_artifact
end

local function wordPosition(reader)
    for y = 8, math.min(300, screen:getHeight() / 3), 8 do
        for x = 8, math.min(300, screen:getWidth() / 2), 8 do
            local pos = Geom:new{ x = x, y = y }
            local page = reader.view:screenToPageTransform(pos)
            local word = page and reader.document:getWordFromPosition(page, true)
            if word and word.word == "Reader" then return pos end
        end
    end
    error("Could not find the fixture word")
end

local function stock(reader)
    shot("reading")
    reader.menu:onShowMenu(1)
    shot("reading-top-navigation")
    local menu = reader.menu.menu_container[1]
    for tab = 2, #menu.tab_item_table do
        if not menu.tab_item_table[tab].callback then
            menu:switchMenuTab(tab)
            shot("reading-top-tab-" .. tab)
        end
    end
    reader.menu:onCloseReaderMenu()
    reader.config:onShowConfigMenu()
    local config = assert(reader.config.config_dialog)
    shot("reading-bottom")
    for tab = 2, #config.config_options do
        config:onShowConfigPanel(tab)
        shot("reading-bottom-tab-" .. tab)
    end
    reader.config:onCloseConfigMenu()
    reader:handleEvent(Event:new("ShowSkimtoDialog"))
    local skim = UIManager:getTopmostVisibleWidget()
    assert(skim ~= reader)
    shot("reading-skim")
    UIManager:close(skim)
    reader.bookmark:onToggleBookmark()
    reader.bookmark:onShowBookmark()
    local bookmarks = UIManager:getTopmostVisibleWidget()
    assert(bookmarks ~= reader)
    shot("bookmarks")
    UIManager:close(bookmarks)
    local highlight = reader.highlight
    highlight:onHold(nil, { pos = wordPosition(reader) })
    highlight:onHoldRelease()
    assert(highlight.highlight_dialog)
    shot("highlight")
    local layout = assert(io.open(output .. "/geometry.tsv", "w"))
    layout:write("surface\trow\tcolumn\tx\ty\tw\th\n")
    for row, buttons in ipairs(highlight.highlight_dialog.buttontable.buttons_layout) do
        for column, button in ipairs(buttons) do
            local d = button.dimen
            layout:write(string.format("selection\t%d\t%d\t%d\t%d\t%d\t%d\n", row, column, d.x, d.y, d.w, d.h))
        end
    end
    layout:close()
    highlight:onClose()
    reader.dictionary:showDict("Choice", {{
        dict = "Fixture dictionary",
        word = "Choice",
        definition = "The act of choosing between two or more possibilities.",
    }}, {})
    assert(UIManager:getTopmostVisibleWidget() == reader.dictionary.dict_window)
    shot("dictionary")
end

local function run(remaining)
    local reader = require("apps/reader/readerui").instance
    if remaining > 0 and (not reader or UIManager:getTopmostVisibleWidget() ~= reader) then
        UIManager:scheduleIn(0.1, function() run(remaining - 1) end)
        return
    end
    local function continue(err)
        if err then
            print(err)
            UIManager:quit(1)
            return
        end
        local ok, result = xpcall(function()
            assert(reader and UIManager:getTopmostVisibleWidget() == reader, "Fixture book did not open")
            if mode == "stock" then stock(reader) else return project(reader) end
        end, debug.traceback)
        if not ok then
            print(result)
            UIManager:quit(1)
            return
        end
        UIManager:tickAfterNext(function()
            if result then
                -- A scheduled callback can run before the queued refreshes release closed widgets.
                UIManager:forceRePaint()
                -- Compiled LuaJIT traces can keep otherwise unreachable fixtures alive.
                jit.flush()
            end
            collectgarbage("collect")
            collectgarbage("collect")
            local retained = result and next(result)
            if retained then
                print("A closed artifact picker retained its " .. retained)
                UIManager:quit(1)
            else
                print("KINDLE_UI_TEST_OK")
                UIManager:quit(0)
            end
        end)
    end
    if baseline then
        continue()
        return
    end
    local ok, err = xpcall(function()
        assert(reader and UIManager:getTopmostVisibleWidget() == reader, "Fixture book did not open")
        local directory = assert(os.getenv("KINDLE_MENU_DESIGN_SCENARIO"):match("^(.+)/[^/]+$"))
        local control = dofile(directory .. "/stock-controls.lua")
        control.native(output)
        control.captions(output)
        control.dividers(output)
        if mode == "stock" then
            control.native(output, true)
            control.standalone(output, assert(os.getenv("KINDLE_STANDALONE_ASSISTANT_MODULES")))
        end
        control.wikipedia(reader, output, mode, continue)
    end, debug.traceback)
    if not ok then continue(err) end
end

UIManager:nextTick(function() run(100) end)
