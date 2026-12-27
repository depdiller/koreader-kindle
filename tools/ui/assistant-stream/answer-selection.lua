local controls = ...
local UIManager = controls.UIManager
local Device = controls.Device
local Event = controls.Event
local Geom = controls.Geom
local time = controls.time

return function(reader, output)
    local viewer = require("koassistant_chatgptviewer"):new{
        title = "Fixture",
        text = "A streamed fixture is available to read.",
        configuration = { features = { render_markdown = false } },
        _ui = reader,
    }
    UIManager:show(viewer)
    UIManager:forceRePaint()
    local inner = viewer.scroll_text_w.text_widget
    local x, y = inner:_getXYForCharPos(8)
    local point = Geom:new{ x = inner.dimen.x + x, y = inner.dimen.y + y + 3 }
    local function selectAnswer()
        for _, name in ipairs({ "hold", "hold_release" }) do
            UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = point, time = time.now() }))
        end
        local menu = assert(viewer._text_selection_popup, "The answer selection did not open its menu")
        UIManager:forceRePaint()
        assert(inner.highlight_rects, "Answer selection is not visible")
        return menu
    end
    local menu = selectAnswer()
    UIManager:close(menu)
    assert(not viewer._text_selection_popup and not inner.highlight_rects
        and UIManager:getTopmostVisibleWidget() == viewer,
        "Directly closing the answer menu retained the selection")
    menu = selectAnswer()
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", pos = Geom:new{ x = 1, y = 1 }, time = time.now() }))
    assert(not UIManager:isWidgetShown(menu) and not inner.highlight_rects
        and UIManager:getTopmostVisibleWidget() == viewer, "Outside tap did not dismiss only the answer menu")
    menu = selectAnswer()
    Device.screen:shot(output .. "/answer-selection-menu.png")
    UIManager:close(viewer)
    assert(not UIManager:isWidgetShown(menu) and UIManager:getTopmostVisibleWidget() == reader,
        "Closing the answer retained a selection menu")
end
