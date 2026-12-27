local controls = ...
local Geom = controls.Geom
local UIManager = controls.UIManager
local gesture = controls.gesture
local tap = controls.tap
local tapRange = controls.tapRange
local tapBottomOf = controls.tapBottomOf

return function(reader, session)
    local browser = session.browser
    local output = session.output
    local screen = session.screen
    local baseline = session.baseline
    local record = session.record
    local target = session.target
    local checkTarget = session.checkTarget
    local checkViewerTargets = session.checkViewerTargets
    local _ = session._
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
    local categories = assert(browser.menu)
    assert(categories.item_table[1].text == _("Cast"))
    tap(categories.item_group[1])
    tap(categories.item_group[1])
    local viewer = assert(browser._detail_viewer)
    assert(viewer.scroll_text_w.text_widget.lines_per_page >= 3, "Linked items displaced the reading area")
    local open_connections = assert(viewer.button_table:getButtonById("connections"),
        "Many linked items did not consolidate into a scrollable list")
    checkViewerTargets(viewer, "connections-source")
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
    checkViewerTargets(viewer, "connected-item")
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
end
