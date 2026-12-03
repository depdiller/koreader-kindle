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
    local function checkMenu(position)
        local menu = assert(viewer._text_selection_popup, "X-Ray selection did not open a menu")
        local box = menu:getContentSize()
        local selection = assert(inner.highlight_rects, "X-Ray selection is no longer visible")
        assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
            and box.y + box.h <= screen:getHeight(), "X-Ray selection menu is offscreen at " .. position)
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
    geometry:close()
    assert(#violations == 0, table.concat(violations, "; "))

    local first, last, word, phrase = wordAt(inner, 2, true)
    selectText(first)
    local dictionary = assert(reader.dictionary.dict_window)
    assert(UIManager:isWidgetShown(dictionary) and dictionary.word == word and not viewer._text_selection_popup,
        "Holding one word did not open its Dictionary entry")
    dictionary:onClose()
    assert(UIManager:getTopmostVisibleWidget() == viewer)

    selectText(first, last)
    local menu = assert(viewer._text_selection_popup)
    tap(assert(menu:getButtonById("lookup_selection")))
    dictionary = assert(reader.dictionary.dict_window)
    assert(UIManager:isWidgetShown(dictionary) and dictionary.word == phrase and not viewer._text_selection_popup,
        "Dictionary opened for " .. dictionary.word .. " instead of " .. phrase)
    dictionary:onClose()
    assert(UIManager:getTopmostVisibleWidget() == viewer)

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
    UIManager:close(categories)
end

return function(reader, _, output, finish)
    local ok, err = xpcall(function() run(reader, output) end, debug.traceback)
    finish(ok, err)
end
