local controls = ...
local Device = controls.Device
local Geom = controls.Geom
local UIManager = controls.UIManager
local gesture = controls.gesture
local tap = controls.tap
local tapRange = controls.tapRange
local tapBottomOf = controls.tapBottomOf
local wordAt = controls.wordAt
local selectText = controls.selectText

return function(reader, viewer, categories, session, header)
    local inner = header.inner
    local title = header.title
    local dock = header.dock
    local close = header.close
    local settings = header.settings
    local browser = session.browser
    local output = session.output
    local screen = session.screen
    local record = session.record
    local violations = session.violations
    local checkViewerTargets = session.checkViewerTargets
    checkViewerTargets(viewer, "before-settings")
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
    checkViewerTargets(viewer, "after-settings")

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
end
