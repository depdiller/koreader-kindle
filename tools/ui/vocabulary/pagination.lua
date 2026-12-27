local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local fixture = ...
local tapCenter = fixture.controls.tapCenter
local widgetAction = fixture.controls.widgetAction
local assertOnScreen = fixture.lookup.assertOnScreen
local dismissNotification = fixture.lookup.dismissNotification
local vocabularyRow = fixture.state.vocabularyRow

return function(widget, output, db_path, minimum, listFooter, initial_footer, exact_boundary)
    local db = SQ3.open(db_path)
    local seed_count = widget._list_items_per_page + 1 - #widget._list_items
    local seed = db:prepare([[
        INSERT INTO vocabulary (word, title_id, create_time, due_time, note, source)
            SELECT ?, title_id, ?, ?, 'Pagination definition', source FROM vocabulary WHERE word = 'Reader'
    ]])
    local now = os.time()
    db:exec("UPDATE vocabulary SET due_time = " .. (now + 3600) .. " WHERE word = 'Reader'")
    for i = 1, seed_count do
        seed:bind("Pagination fixture " .. i, now + i, now + 3600):step()
        seed:clearbind():reset()
    end
    seed:close()
    db:close()
    widget:reloadItems()
    assert(widget._list_pages == 2 and widget._list_page == 1, "Expected two fixture pages")
    local first = listFooter()
    Device.screen:shot(output .. "/vocabulary-list-first.png")

    local function swipe(direction)
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "swipe", direction = direction, time = time.now(),
            pos = Geom:new{ x = widget.dimen.x + 10, y = widget.dimen.y + 10 },
        }))
    end
    swipe("east")
    assert(widget._list_page == 2, "Previous-page swipe did not wrap to the last page")
    local last = listFooter()
    Device.screen:shot(output .. "/vocabulary-list-last.png")
    local geometry = assert(io.open(output .. "/vocabulary-pagination.tsv", "w"))
    geometry:write("state\tbutton\tx\ty\tw\th\tenabled\trow_height\titems_per_page\n")
    local ppi = Device.screen:getDPI()
    local adequate_target_sizes = true
    for _, state in ipairs({ { "first", first }, { "last", last } }) do
        for index, control in ipairs(state[2]) do
            local box = control.dimen
            assertOnScreen(box)
            geometry:write(("%s\t%d\t%d\t%d\t%d\t%d\t%s\t%d\t%d\n")
                :format(state[1], index, box.x, box.y, box.w, box.h, tostring(control.enabled),
                    widget._list_row_height, widget._list_items_per_page))
            if control.enabled then
                adequate_target_sizes = adequate_target_sizes and math.min(box.w, box.h) * 25.4 / ppi >= 9.6
            end
        end
    end
    geometry:close()
    local function tapNavEdge(button, x_offset)
        local box = button.dimen
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "tap", time = time.now(),
            pos = Geom:new{ x = box.x + x_offset, y = box.y + 1 },
        }))
    end
    tapNavEdge(last[4], last[4].dimen.w - 2)
    assert(widget._list_page == 1, "Next-page button did not wrap to the first page")
    tapNavEdge(listFooter()[5], 1)
    assert(widget._list_page == 2, "Last-page button did not respond near its edge")
    tapNavEdge(listFooter()[1], 1)
    assert(widget._list_page == 1, "First-page button did not respond near its edge")
    swipe("west")
    assert(widget._list_page == 2, "Next-page swipe did not reach the last page")

    local word = widget._list_items[#widget._list_items].word
    local samples = assert(io.open(output .. "/vocabulary-list-input.tsv", "w"))
    samples:write("gesture\tzone\tx\ty\tresult\n")
    local function rowInput(kind, zone, expected)
        UIManager:forceRePaint()
        local content = widget.main_content[2][1][1]
        local check, text = content[1].dimen, content[2].dimen
        assert(check.x + check.w == text.x and check.y == text.y and check.h == text.h,
            "The Words row has a gap or overlapping touch zones")
        local x = zone == "checkbox" and text.x - 1 or text.x + (exact_boundary and 0 or 1)
        local y = text.y + math.floor(text.h / 2)
        UIManager:sendEvent(Event:new("Gesture", {
            ges = kind, pos = Geom:new{ x = x, y = y }, time = time.now(),
        }))
        local active = UIManager:getTopmostVisibleWidget()
        local result = active == widget and (widget._list_selected[widget._list_items[#widget._list_items].id or word] and "selected" or "unselected")
            or active.title == word and "card" or "unexpected window"
        samples:write(("%s\t%s\t%d\t%d\t%s\n"):format(kind, zone, x, y, result))
        samples:flush()
        if exact_boundary and kind == "tap" and zone == "text" and result == "selected" then
            error("WORDS_BOUNDARY_TAP_SELECTED_CHECKBOX")
        end
        assert(result == expected, ("Wrong action at the Words row boundary: %s %s produced %s")
            :format(kind, zone, result))
        if result == "card" then
            UIManager:close(active)
            assert(UIManager:getTopmostVisibleWidget() == widget and not next(widget._list_selected))
        end
    end
    rowInput("tap", "text", "card")
    rowInput("hold", "checkbox", "selected")
    rowInput("hold", "text", "unselected")
    rowInput("tap", "checkbox", "selected")
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-list-selected.png")
    listFooter()
    local actions = widget.layout[#widget.layout]
    local clear = widgetAction(widget, "Clear selection")
    local delete = widgetAction(widget, "Delete")
    assert(#actions == 2 and clear.detail == "1 selected" and clear.dimen.y == delete.dimen.y
        and delete.dimen.h >= minimum and clear.dimen.h >= minimum)
    tapCenter(clear.dimen)
    assert(not next(widget._list_selected) and widgetAction(widget, "Start review"))
    rowInput("tap", "checkbox", "selected")
    samples:close()
    tapCenter(widgetAction(widget, "Delete").dimen)
    local confirmation = UIManager:getTopmostVisibleWidget()
    confirmation.ok_callback()
    UIManager:close(confirmation)
    dismissNotification("1 card deleted.")
    local final_footer = listFooter()
    Device.screen:shot(output .. "/vocabulary-list-after-delete.png")
    assert(not vocabularyRow(word) and widget._list_pages == 1 and widget._list_page == 1,
        "Deleting the last item did not return to the last valid page")
    assert(initial_footer[1].detail == "1 card due" and final_footer[1].detail == "0 cards due"
        and final_footer[1] == widgetAction(widget, "Start review"),
        "A one-page List has separate pagination or count")
    assert(not first[1].enabled and first[2].enabled and first[4].enabled and first[5].enabled,
        "First page disabled wraparound or offered a jump to itself")
    assert(last[1].enabled and last[2].enabled and last[4].enabled and not last[5].enabled,
        "Last page disabled wraparound or offered a jump to itself")
    assert(adequate_target_sizes, "An active Vocabulary navigation control is smaller than 9.6 mm")
    widget:onShowMenu()
    local open_menu = UIManager:getTopmostVisibleWidget()
    assert(open_menu ~= widget and open_menu:getButtonById("cloud_sync"))
    widget:onClose()
    assert(not UIManager:isWidgetShown(widget) and not UIManager:isWidgetShown(open_menu) and not widget._actions_menu,
        "Vocabulary menu remained open after programmatic close of its owner")
end
