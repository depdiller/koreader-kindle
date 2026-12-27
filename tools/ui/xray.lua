local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local function gesture(name, point)
    UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = point, time = time.now() }))
end

local function tap(widget)
    local box = widget.dimen
    gesture("tap", Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) })
    UIManager:forceRePaint()
end

local function tapRange(widget)
    for _, ranges in pairs(widget.ges_events) do
        for _, range in ipairs(ranges) do
            if range.ges == "tap" and range.range then
                if type(range.range) == "function" then return assert(range.range()) end
                return range.range
            end
        end
    end
    error("No tap range for " .. (widget.text or widget.icon or "X-Ray widget"))
end

local function tapBottomOf(box)
    local screen = Device.screen
    gesture("tap", Geom:new{
        x = box.x + math.floor(box.w / 2),
        y = math.min(box.y + box.h, screen:getHeight()) - 1,
    })
    UIManager:forceRePaint()
end

local function wordAt(text, line_number, from_right)
    local line = assert(text.vertical_string_list[line_number])
    local words = {}
    for offset, word in text.text:sub(line.offset, line.end_offset):gmatch("()(%a+)") do
        words[#words + 1] = { word = word, index = line.offset + offset - 1 }
    end
    local function point(word)
        local x, y = text:_getXYForCharPos(word.index + math.floor(#word.word / 2))
        return Geom:new{ x = text.dimen.x + x, y = text.dimen.y + y + math.floor(text.line_height_px / 2) }
    end
    local index = from_right and #words - 1 or 1
    local first, second = assert(words[index]), assert(words[index + 1])
    local phrase = text.text:sub(first.index, second.index + #second.word - 1)
    return point(first), point(second), first.word, phrase
end

local function selectText(first, last)
    gesture("hold", first)
    if last then gesture("hold_pan", last) end
    gesture("hold_release", last or first)
    UIManager:forceRePaint()
end

local function run(reader, output)
    local screen = Device.screen
    local baseline = os.getenv("KINDLE_DESIGN_BASELINE") == "1"
    local Browser = require("koassistant_xray_browser")
    local _ = require("koassistant_gettext")
    local browser = setmetatable({}, { __index = Browser })
    browser:show({
        type = "fiction",
        current_state = { summary = ("Reader watches the ships cross the narrow harbour. "):rep(75) },
    }, { title = "Fixture", enable_emoji = false, plugin = reader.koassistant }, reader)
    UIManager:forceRePaint()

    local categories = assert(browser.menu)
    assert(categories.item_table[1].text == _("Current State"))
    if not baseline then
        local boundary = categories.item_group[1]
        assert(boundary.entry.separator and boundary.line_color == categories.section_line_color
            and not categories.item_group[2].entry.separator
            and categories.item_group[2].line_color == categories.line_color
            and categories.section_line_color ~= categories.line_color,
            "X-Ray should distinguish the boundary between categories and tools")
    end
    tap(categories.item_group[1])
    local viewer = assert(browser._detail_viewer)
    local inner = viewer.scroll_text_w.text_widget
    local title, dock = viewer.titlebar.dimen, viewer.button_table.dimen
    local close = assert(viewer.titlebar.right_button)
    local settings = assert(viewer.titlebar.left_button)
    local geometry = assert(io.open(output .. "/xray-geometry.tsv", "w"))
    geometry:write("position\tregion\tx\ty\tw\th\n")
    local function record(position, region, box)
        geometry:write(string.format("%s\t%s\t%d\t%d\t%d\t%d\n", position, region, box.x, box.y, box.w, box.h))
    end
    local violations = {}
    local target = math.ceil(9.6 * (Device:getDeviceScreenDPI() or screen:getDPI()) / 25.4)
    local function checkTarget(position, name, box)
        record(position, name, box)
        local width = math.min(box.x + box.w, screen:getWidth()) - math.max(0, box.x)
        local height = math.min(box.y + box.h, screen:getHeight()) - math.max(0, box.y)
        if width < target or height < target then
            violations[#violations + 1] = string.format("%s %s is %d×%d px, need %d",
                position, name, width, height, target)
        end
    end
    local function checkViewerTargets(position)
        local active_title = viewer.titlebar
        for _, name in ipairs{ "left_button", "right_button" } do
            local button = assert(active_title[name])
            local range = tapRange(button)
            checkTarget(position, name, range)
            assert(range:notIntersectWith(viewer.scroll_text_w.text_widget.dimen),
                "A title button overlaps selectable text")
        end
        for i, row in ipairs(viewer.button_table.buttons_layout) do
            for j, button in ipairs(row) do
                if button ~= active_title.left_button then
                    checkTarget(position, string.format("dock-%d-%d", i, j), tapRange(button))
                end
            end
        end
    end
    checkViewerTargets("before-settings")
    local function checkMenu(position)
        local menu = assert(viewer._text_selection_popup, "X-Ray selection did not open a menu")
        local box = menu:getContentSize()
        local selection = assert(inner.highlight_rects, "X-Ray selection is no longer visible")
        assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
            and box.y + box.h <= screen:getHeight(), "X-Ray selection menu is offscreen at " .. position)
        local frame = viewer.frame.dimen
        local clearance = require("kindle_action_layout").frameClearance()
        assert(box.x >= frame.x + clearance and box.x + box.w <= frame.x + frame.w - clearance
            and box.y >= frame.y + clearance and box.y + box.h <= frame.y + frame.h - clearance,
            "X-Ray selection menu crosses the viewer border")
        screen:shot(output .. "/xray-" .. position .. ".png")
        record(position, "menu", box)
        record(position, "title", title)
        record(position, "dock", dock)
        record(position, "close", close.dimen)
        record(position, "settings", settings.dimen)
        if box:intersectWith(title) then violations[#violations + 1] = position .. " covers the title" end
        if box:intersectWith(close.dimen) then violations[#violations + 1] = position .. " covers Close" end
        if box:intersectWith(settings.dimen) then violations[#violations + 1] = position .. " covers Settings" end
        if box:intersectWith(dock) then violations[#violations + 1] = position .. " covers reading actions" end
        local gap = math.huge
        for _, rect in ipairs(selection) do
            local selected = Geom:new{ x = inner.dimen.x + rect.x, y = inner.dimen.y + rect.y, w = rect.w, h = rect.h }
            record(position, "selection", selected)
            if box:intersectWith(selected) then violations[#violations + 1] = position .. " covers selected text" end
            local dx = math.max(selected.x - box.x - box.w, box.x - selected.x - selected.w, 0)
            local dy = math.max(selected.y - box.y - box.h, box.y - selected.y - selected.h, 0)
            gap = math.min(gap, dx + dy)
        end
        assert(gap <= screen:scaleBySize(16), "X-Ray selection menu is detached at " .. position)
        return menu
    end
    for _, position in ipairs{
        { "top-left", 1, false },
        { "top-right-2", 2, true },
        { "top-right-3", 3, true },
        { "top-right-4", 4, true },
        { "bottom-right", inner.lines_per_page, true },
    } do
        local first, last = wordAt(inner, position[2], position[3])
        selectText(first, last)
        local menu = checkMenu(position[1])
        local outside = Geom:new{ x = 1, y = math.floor(screen:getHeight() / 2) }
        gesture("tap", outside)
        assert(not UIManager:isWidgetShown(menu) and UIManager:getTopmostVisibleWidget() == viewer
            and not inner.highlight_rects, "An outside tap failed to dismiss only the selection menu")
    end

    local first, last, word, phrase = wordAt(inner, 2, true)
    selectText(first)
    local dictionary = assert(reader.dictionary.dict_window)
    assert(UIManager:isWidgetShown(dictionary) and dictionary.word == word and not viewer._text_selection_popup,
        "Holding one word did not open its Dictionary entry")
    dictionary:onClose()
    assert(UIManager:getTopmostVisibleWidget() == viewer)

    local plugin = assert(reader.koassistant)
    local features = plugin.settings:readSetting("features")
    local original_hook = features.enable_dictionary_hook
    features.enable_dictionary_hook = false
    selectText(first, last)
    local menu = assert(viewer._text_selection_popup)
    tap(assert(menu:getButtonById("lookup_selection")))
    dictionary = assert(reader.dictionary.dict_window)
    assert(UIManager:isWidgetShown(dictionary) and dictionary.word == phrase and not viewer._text_selection_popup,
        "Dictionary opened for " .. dictionary.word .. " instead of " .. phrase)
    dictionary:onClose()
    assert(UIManager:getTopmostVisibleWidget() == viewer)
    features.enable_dictionary_hook = original_hook

    local NetworkMgr = require("ui/network/manager")
    local Dialogs = require("koassistant_dialogs")
    local original_online, original_execute = NetworkMgr.runWhenOnline, Dialogs.executeDirectAction
    local highlight = reader.highlight
    local original_selection = highlight.selected_text
    local config
    NetworkMgr.runWhenOnline = function(_, callback) callback() end
    Dialogs.executeDirectAction = function(_, action, _, request)
        assert(action.id == "dictionary", "Dict AI launched the wrong action")
        config = request.features
    end
    local ok, err = xpcall(function()
        highlight.selected_text = { text = "Reader" }
        reader.dictionary:onLookupWord("Reader", true, nil, highlight)
        dictionary = assert(reader.dictionary.dict_window)
        assert(UIManager:isWidgetShown(dictionary) and dictionary.highlight == highlight)
        local ai = assert(dictionary.button_table:getButtonById("koa_dictionary_dictionary"))
        assert(ai.text == "Dict AI")
        ai.callback()
        dictionary:onClose()
        assert(config and config.selection_data and config.selection_data.text == "Reader",
            "A lookup from X-Ray with the hook disabled dropped the next book selection")
    end, debug.traceback)
    highlight.selected_text = original_selection
    NetworkMgr.runWhenOnline, Dialogs.executeDirectAction = original_online, original_execute
    assert(ok, err)

    if Device:hasClipboard() then
        selectText(first, last)
        menu = assert(viewer._text_selection_popup)
        tap(assert(menu:getButtonById("copy_selection")))
        assert(Device.input.getClipboardText() == phrase and not viewer._text_selection_popup)
    end

    selectText(first, last)
    menu = assert(viewer._text_selection_popup)
    tap(close)
    assert(UIManager:isWidgetShown(viewer) and not UIManager:isWidgetShown(menu))
    tap(close)
    assert(UIManager:getTopmostVisibleWidget() == categories and not UIManager:isWidgetShown(viewer))
    tap(categories.item_group[1])
    viewer = assert(browser._detail_viewer)
    inner = viewer.scroll_text_w.text_widget
    first, last = wordAt(inner, 2, true)
    selectText(first, last)
    menu = assert(viewer._text_selection_popup)
    UIManager:close(viewer)
    assert(UIManager:getTopmostVisibleWidget() == categories and not UIManager:isWidgetShown(menu))

    tap(categories.item_group[1])
    viewer = assert(browser._detail_viewer)
    local button_table = viewer.button_table
    local before = viewer.scroll_text_w
    tapBottomOf(tapRange(assert(button_table:getButtonById("bottom"))))
    local low, high = before.text_widget:getVisibleHeightRatios()
    assert(low > 0 and high == 1, "The dock did not scroll to the end of X-Ray Details")
    tapBottomOf(tapRange(assert(button_table:getButtonById("top"))))
    assert(before.text_widget:getVisibleHeightRatios() == 0, "The dock did not scroll to the first line")

    tapBottomOf(tapRange(viewer.titlebar.left_button))
    local settings_menu = UIManager:getTopmostVisibleWidget()
    assert(settings_menu ~= viewer and settings_menu.buttontable, "The bottom edge of Settings does not open its menu")
    tap(settings_menu.buttontable.buttons_layout[2][1]) -- Monospace font
    assert(viewer.scroll_text_w ~= before, "Settings did not reinitialize Details")
    UIManager:close(settings_menu)
    UIManager:forceRePaint()
    checkViewerTargets("after-settings")

    inner = viewer.scroll_text_w.text_widget
    first, last = wordAt(inner, 1, false)
    gesture("hold", first)
    local initial = inner.highlight_rects and inner.highlight_rects[1].w
    gesture("hold_pan", last)
    if not initial or not inner.highlight_rects or inner.highlight_rects[1].w <= initial then
        violations[#violations + 1] = "Selection does not extend while dragging after Settings"
    end
    gesture("hold_release", last)
    UIManager:forceRePaint()
    if not viewer._text_selection_popup or not inner.highlight_rects then
        violations[#violations + 1] = "Selection or its highlight disappears after Settings"
    end
    local close_range = tapRange(viewer.titlebar.right_button)
    if viewer._text_selection_popup then tapBottomOf(close_range) end
    tapBottomOf(close_range)
    assert(UIManager:getTopmostVisibleWidget() == categories, "The bottom edge of Close does not dismiss Details")
    screen:shot(output .. "/xray-closed-after-settings.png")
    UIManager:close(categories)
    local source_name = "南海潮汐記録館の記録係"
    local connections, characters = {}, {
        { name = source_name, description = ("Readers study the harbour charts. "):rep(30) },
    }
    characters[1].connections = connections
    local connection_count = 54
    for i = 1, connection_count do
        connections[i] = string.format("Harbour reader %03d", i)
        characters[i + 1] = {
            name = connections[i],
            description = "The reader studies the ships.",
            connections = i == connection_count and { connections[1] } or {},
        }
    end
    browser:show({ type = "fiction", characters = characters }, { title = "Fixture", enable_emoji = false }, reader)
    UIManager:forceRePaint()
    categories = assert(browser.menu)
    assert(categories.item_table[1].text == _("Cast"))
    tap(categories.item_group[1])
    tap(categories.item_group[1])
    viewer = assert(browser._detail_viewer)
    assert(viewer.scroll_text_w.text_widget.lines_per_page >= 3, "Linked items displaced the reading area")
    local open_connections = assert(viewer.button_table:getButtonById("connections"),
        "Many linked items did not consolidate into a scrollable list")
    checkViewerTargets("connections-source")
    screen:shot(output .. "/xray-connections-detail.png")
    tapBottomOf(tapRange(open_connections))
    local connections_dialog = assert(viewer._assistant_submenu)
    local connections_box = connections_dialog:getContentSize()
    local right_margin = screen:getWidth() - connections_box.x - connections_box.w
    record("connections-list", "dialog", connections_box)
    assert(math.min(connections_box.x, right_margin) >= target,
        string.format("The outside tap zones of Connections are %d/%d px, need %d",
            connections_box.x, right_margin, target))
    gesture("tap", Geom:new{
        x = math.floor(connections_box.x / 2),
        y = connections_box.y + math.floor(connections_box.h / 2),
    })
    assert(not viewer._assistant_submenu and UIManager:getTopmostVisibleWidget() == viewer,
        "An outside tap did not dismiss only the connections list")
    tap(assert(viewer.button_table:getButtonById("connections")))
    connections_dialog = assert(viewer._assistant_submenu)
    assert(connections_dialog.cropping_widget and #connections_dialog.buttons == connection_count,
        "Some linked items are unavailable")
    local scrollbar = assert(connections_dialog.cropping_widget._v_scroll_bar)
    tapBottomOf(assert(tapRange(scrollbar)))
    local end_button = assert(connections_dialog:getButtonById("connection_" .. connection_count))
    assert(end_button.dimen:intersectWith(connections_dialog.cropping_widget.dimen), "Scrolling did not expose the last linked item")
    screen:shot(output .. "/xray-connections-list.png")
    tap(end_button)
    assert(not UIManager:isWidgetShown(viewer) and not UIManager:isWidgetShown(connections_dialog))
    viewer = assert(browser._detail_viewer)
    assert(viewer.title:find(connections[connection_count], 1, true))
    assert(viewer.button_table:getButtonById("connection_1") and not viewer._assistant_submenu,
        "A short connection list is not directly accessible")
    local back = assert(viewer.button_table:getButtonById("back"))
    assert(back.text:find(source_name, 1, true), "The source name was cut before laying out Back")
    tapBottomOf(tapRange(assert(viewer.button_table:getButtonById("next"))))
    viewer = assert(browser._detail_viewer)
    assert(viewer.title:find(connections[1], 1, true), "Next did not wrap within the linked list")
    tapBottomOf(tapRange(assert(viewer.button_table:getButtonById("prev"))))
    viewer = assert(browser._detail_viewer)
    assert(viewer.title:find(connections[connection_count], 1, true), "Previous did not wrap within the linked list")
    checkViewerTargets("connected-item")
    screen:shot(output .. "/xray-connections-linked.png")
    tapBottomOf(tapRange(assert(viewer.button_table:getButtonById("back"))))
    viewer = assert(browser._detail_viewer)
    assert(viewer.title:find(source_name, 1, true), "Back did not return to the originating Details")
    tap(assert(viewer.button_table:getButtonById("connections")))
    connections_dialog = assert(viewer._assistant_submenu)
    UIManager:close(viewer)
    assert(UIManager:getTopmostVisibleWidget() == categories and not UIManager:isWidgetShown(connections_dialog),
        "The connections dialog outlived its Details")
    UIManager:close(categories)

    local long_names = {
        "Archivist of the Northern Harbour Observatory and Guardian of the Western Charts",
        "Archivist of the Northern Harbour Observatory and Guardian of the Eastern Charts",
    }
    browser:show({ type = "fiction", characters = {
        { name = "Harbour Master", description = ("Readers study the harbour charts. "):rep(30), connections = long_names },
        { name = long_names[1], description = "Studies the western charts." },
        { name = long_names[2], description = "Studies the eastern charts." },
    }}, { title = "Fixture", enable_emoji = false }, reader)
    UIManager:forceRePaint()
    categories = assert(browser.menu)
    tap(categories.item_group[1])
    tap(categories.item_group[1])
    viewer = assert(browser._detail_viewer)
    assert(viewer.scroll_text_w.text_widget.lines_per_page >= 3)
    screen:shot(output .. "/xray-long-names-detail.png")
    open_connections = viewer.button_table:getButtonById("connections")
    if open_connections then
        tap(open_connections)
        connections_dialog = assert(viewer._assistant_submenu)
        for i, name in ipairs(long_names) do
            local button = assert(connections_dialog:getButtonById("connection_" .. i))
            assert(button.text == name and not button.did_truncation_tweaks
                and not button.label_widget.line_with_ellipsis, "A connection name is cut")
            checkTarget("long-connections", "name-" .. i, tapRange(button))
        end
        screen:shot(output .. "/xray-long-names-list.png")
        tap(assert(connections_dialog:getButtonById("connection_2")))
        viewer = assert(browser._detail_viewer)
        assert(viewer.title:find("Eastern Charts", 1, true))
        tap(assert(viewer.button_table:getButtonById("back")))
        viewer = assert(browser._detail_viewer)
        assert(viewer.title:find("Harbour Master", 1, true))
    else
        assert(baseline, "Long names in a narrow dock did not move to a list")
        checkTarget("long-connections-inline", "name-1", tapRange(assert(viewer.button_table:getButtonById("connection_1"))))
    end
    viewer:onClose()
    local toc = reader.toc.toc
    reader.toc.toc = {
        { title = "Harbour", depth = 1, page = 1 },
        { title = "Western charts", depth = 2, page = 2 },
        { title = "Observatory", depth = 1, page = 3 },
    }
    browser.coverage_page = 1
    browser.is_complete = false
    local function chapterShot(name)
        local container = assert(UIManager:getTopmostVisibleWidget())
        local menu = assert(container[1])
        assert(menu.item_group[2].entry.separator and not menu.item_group[3].entry.separator)
        if not baseline then
            local Blitbuffer = require("ffi/blitbuffer")
            assert(menu.item_group[2].line_color == Blitbuffer.COLOR_GRAY
                and menu.item_group[3].line_color == Blitbuffer.COLOR_WHITE)
        end
        UIManager:forceRePaint()
        screen:shot(output .. "/" .. name .. ".png")
        UIManager:close(container)
    end
    browser:showChapterPicker("all")
    chapterShot("xray-mention-chapters")
    browser:_showFlatChapterPicker({
        { title = "Pages 1–2", start_page = 1, end_page = 2 },
        { title = "Pages 3–4", start_page = 3, end_page = 4, unread = true },
    }, "all")
    chapterShot("xray-mention-page-ranges")
    reader.toc.toc = toc
    UIManager:close(categories)

    geometry:close()
    assert(#violations == 0, table.concat(violations, "; "))
end

local function checkEmptyRotation(later, finish)
    local screen = Device.screen
    local mode, width, height = screen:getRotationMode(), screen:getWidth(), screen:getHeight()
    local Browser = require("koassistant_xray_browser")
    local browser = setmetatable({}, { __index = Browser })
    browser:show({ type = "fiction", current_state = {} }, { title = "Empty fixture", enable_emoji = false })
    UIManager:forceRePaint()
    local categories = assert(browser.menu)
    tap(categories.item_group[1])
    local viewer = assert(browser._detail_viewer)
    assert(#viewer.scroll_text_w.text_widget.vertical_string_list == 0, "The fixture must exercise Details with no lines")
    UIManager:sendEvent(Event:new("SetRotationMode", (mode + 1) % 4))
    later(function()
        UIManager:forceRePaint()
        assert(viewer.width == height and viewer.height == width, "Empty X-Ray Details did not resize")
        assert(#viewer.scroll_text_w.text_widget.vertical_string_list == 0)
        tapBottomOf(tapRange(viewer.titlebar.right_button))
        assert(not UIManager:isWidgetShown(viewer) and UIManager:isWidgetShown(categories))
        UIManager:sendEvent(Event:new("SetRotationMode", mode))
        later(function()
            assert(categories.width == width and categories.height == height)
            UIManager:close(categories)
            finish(true)
        end)
    end)
end

local function captureRotation(viewer, screen, output, stage)
    local filename = output .. "/xray-rotation-" .. stage .. ".png"
    screen:shot(filename)
    if os.getenv("KINDLE_VARIANT_CASE") ~= "xray-details" then return end

    local size = require("ui/size")
    local radius = size.radius.window + size.border.window
    local trace = assert(io.open(output .. "/xray-repaint.tsv", stage == "before" and "w" or "a"))
    trace:write("xray-corner\t", stage, "\t", radius, "\n")
    trace:close()
    local Blitbuffer = require("ffi/blitbuffer")
    local canvas = Blitbuffer.new(screen:getWidth(), screen:getHeight(), Blitbuffer.TYPE_BB8)
    local function draw(color, path)
        canvas:fill(color)
        viewer:paintTo(canvas, 0, 0)
        canvas:writePNG(path)
    end
    screen:shot(output .. "/xray-framebuffer-" .. stage .. ".png")
    draw(Blitbuffer.COLOR_WHITE, filename)
    draw(Blitbuffer.COLOR_GRAY, output .. "/xray-gray-" .. stage .. ".png")
    canvas:free()
end

local function checkRotation(reader, output, later, finish)
    local screen = Device.screen
    local mode, width, height = screen:getRotationMode(), screen:getWidth(), screen:getHeight()
    local Browser = require("koassistant_xray_browser")
    local browser = setmetatable({}, { __index = Browser })
    local chapters = {}
    for i = 1, 150 do
        chapters[i] = string.format("Readers follow the harbour record %03d as the ships enter the narrow channel.", i)
    end
    local description = table.concat(chapters, " ")
    local characters = {}
    for i = 1, 60 do
        characters[i] = { name = string.format("Harbour reader %03d", i), description = description }
    end
    browser:show({ type = "fiction", characters = characters }, {
        title = "Rotation fixture", enable_emoji = false, plugin = reader.koassistant,
    }, reader)
    UIManager:forceRePaint()
    local categories = assert(browser.menu)
    tap(categories.item_group[1])
    tap(categories.page_info_right_chev)
    local item = (categories.page - 1) * categories.perpage + 1
    assert(categories.page == 2 and #categories.paths == 1 and #browser.nav_stack == 1)
    local category_title = categories.title_bar.title
    tap(categories.item_group[1])
    local viewer = assert(browser._detail_viewer)
    assert(viewer.title:find(characters[item].name, 1, true))
    viewer.scroll_text_w:scrollToRatio(0.52, false)
    UIManager:forceRePaint()

    local function topCharacter()
        local inner = viewer.scroll_text_w.text_widget
        return inner.vertical_string_list[inner.virtual_line_num].offset
    end

    local function checkViewport(offset)
        UIManager:forceRePaint()
        local w, h = screen:getWidth(), screen:getHeight()
        assert(browser._detail_viewer == viewer and UIManager:isWidgetShown(viewer), "Rotation replaced X-Ray Details")
        assert(viewer.width == w and viewer.height == h, string.format(
            "X-Ray Details retained %dx%d in the %dx%d viewport", viewer.width, viewer.height, w, h))
        assert(browser.menu == categories and categories.dimen.w == w and categories.dimen.h == h
            and categories.title_bar.title == category_title and #categories.paths == 1 and #browser.nav_stack == 1,
            "The category lost its placement or Back path behind Details")
        assert(categories:getPageNumber(item) == categories.page, "The category lost the page of the opened item")
        local close = tapRange(viewer.titlebar.right_button)
        assert(close.x >= 0 and close.y >= 0 and close.x + close.w <= w and close.y + close.h <= h,
            "The Details Close target escaped the viewport")
        assert(viewer.button_table.dimen.y + viewer.button_table.dimen.h <= h, "The dock escaped the viewport")
        local inner = viewer.scroll_text_w.text_widget
        local first = inner.vertical_string_list[inner.virtual_line_num]
        local last = inner.vertical_string_list[math.min(#inner.vertical_string_list,
            inner.virtual_line_num + inner.lines_per_page - 1)]
        assert(first.offset <= offset and offset <= (last.end_offset or last.offset),
            "Rotation lost the last visible reading position")
    end

    captureRotation(viewer, screen, output, "before")
    local offset = topCharacter()
    -- This broadcast models menu-driven rotation and checks geometry even against older sources
    -- where an isolated sensor event never reached the reader in the first place.
    UIManager:broadcastEvent(Event:new("SetRotationMode", (mode + 1) % 4))
    later(function()
        assert(screen:getWidth() == height and screen:getHeight() == width)
        checkViewport(offset)
        captureRotation(viewer, screen, output, "after")
        local old_scroll = viewer.scroll_text_w
        local inner = old_scroll.text_widget
        local first, last = wordAt(inner, inner.virtual_line_num + 1)
        selectText(first, last)
        local selection = assert(viewer._text_selection_popup, "Selection failed after X-Ray Details rotated")
        offset = topCharacter()
        -- Sensor rotation arrives as a normal event with the popup at the top of the stack.
        UIManager:sendEvent(Event:new("SetRotationMode", mode))
        later(function()
            assert(screen:getWidth() == width and screen:getHeight() == height, "The selection menu swallowed sensor rotation")
            checkViewport(offset)
            assert(viewer.scroll_text_w ~= old_scroll and not viewer._text_selection_popup
                and not UIManager:isWidgetShown(selection), "The old anchored selection survived rotation")
            tapBottomOf(tapRange(viewer.titlebar.right_button))
            assert(not UIManager:isWidgetShown(viewer) and UIManager:isWidgetShown(categories),
                "Close did not return to the same category after rotation")
            tap(categories.page_return_arrow)
            assert(#categories.paths == 0 and #browser.nav_stack == 0, "Back stopped returning to the root X-Ray menu")
            UIManager:close(categories)
            checkEmptyRotation(later, finish)
        end)
    end)
end

return function(reader, _, output, done)
    -- Keep the ordinary --xray exercise on the normal engine. Use the same
    -- interpreter for the captured viewer and both comparison canvases.
    local jit = require("jit")
    local variant = os.getenv("KINDLE_VARIANT_CASE") == "xray-details"
    local restore = jit.status() and variant
    local screen = Device.screen
    local restore_upload
    if restore then jit.off() jit.flush() end
    local function finish(...)
        if restore_upload then restore_upload() end
        if restore then jit.on() end
        return done(...)
    end
    local function protected(task)
        local ok, err = xpcall(task, debug.traceback)
        if not ok then finish(false, err) end
    end
    local function later(task)
        UIManager:tickAfterNext(protected, task)
    end
    protected(function()
        if variant then
            local dir = assert(debug.getinfo(1, "S").source:match("^@(.*/)"))
            restore_upload = dofile(dir .. "bb8-upload.lua")(screen)
        end
        run(reader, output)
        checkRotation(reader, output, later, finish)
    end)
end
