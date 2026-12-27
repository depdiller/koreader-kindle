local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local fixture = ...
local tap = fixture.controls.tap
local vocabularyInputDialog = fixture.controls.vocabularyInputDialog
local widgetAction = fixture.controls.widgetAction
local assertOnScreen = fixture.lookup.assertOnScreen

return function(reader, widget, output, minimum, start, answer)
    local search_button = widgetAction(widget, "Search words")
    local filter_button = widgetAction(widget, "Filter books")
    local search, filter = search_button.dimen, filter_button.dimen
    assert(search_button.bordersize == 0 and filter_button.bordersize == 0
        and filter.x - search.x - search.w == Size.line.medium
        and search.w >= minimum and search.h >= minimum and filter.w >= minimum and filter.h >= minimum
        and not search_button.did_truncation_tweaks and not filter_button.did_truncation_tweaks,
        "The word tools should share an aligned bar with separate touch targets")
    local controls = assert(io.open(output .. "/vocabulary-word-actions.tsv", "w"))
    controls:write("label\tx\ty\tw\th\n")
    for _, button in ipairs({ search_button, filter_button, start, answer }) do
        local box = button.dimen
        controls:write(("%s\t%d\t%d\t%d\t%d\n"):format(button.text, box.x, box.y, box.w, box.h))
    end
    controls:close()
    local heading = widget.title_bar
    for _, button in ipairs({ heading.left_button, heading.right_button }) do
        assert(button.dimen:notIntersectWith(search) and button.dimen:notIntersectWith(filter),
            "Title hit target overlaps Vocabulary toolbar")
    end
    tap(search.x + Size.padding.button, search.y + 1)
    local search_dialog = assert(vocabularyInputDialog("Search words"))
    assert(search_dialog:onCloseDialog(), "Could not close the Vocabulary search dialog")
    UIManager:forceRePaint()
    tap(filter.x + filter.w - Size.padding.button, filter.y + 1)
    local books = UIManager:getTopmostVisibleWidget()
    assert(books.title == "Filter words from books")
    UIManager:forceRePaint()
    local row = assert(books.main_content[2][1].dimen)
    local function openBookActions()
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "hold", pos = Geom:new{ x = row.x + math.floor(row.w / 2), y = row.y + math.floor(row.h / 2) },
            time = time.now(),
        }))
        UIManager:forceRePaint()
        return UIManager:getTopmostVisibleWidget()
    end
    local book_actions = openBookActions()
    assert(book_actions ~= books and not book_actions.covers_fullscreen and book_actions.getButtonById,
        "The book row opened a centered modal instead of an attached actions menu")
    local bounds = book_actions:getContentSize()
    assertOnScreen(bounds)
    assert(bounds.y >= row.y + row.h or bounds.y + bounds.h <= row.y,
        "Book actions hid their own row")
    assert(book_actions:getButtonById("select_only") and not book_actions:getButtonById("back"))
    local book_metrics = assert(io.open(output .. "/vocabulary-book-menu-anchor.tsv", "w"))
    book_metrics:write("box\tx\ty\tw\th\n")
    for _, item in ipairs({ { "book row", row }, { "popup", bounds } }) do
        local box = item[2]
        book_metrics:write(string.format("%s\t%d\t%d\t%d\t%d\n", item[1], box.x, box.y, box.w, box.h))
    end
    book_metrics:close()
    Device.screen:shot(output .. "/vocabulary-book-menu.png")
    tap(0, 0)
    assert(not UIManager:isWidgetShown(book_actions) and UIManager:getTopmostVisibleWidget() == books)
    local function tapBookAction(id, checked)
        local actions = openBookActions()
        local box = assert(actions:getButtonById(id)).dimen
        tap(box.x + math.floor(box.w / 2), box.y + math.floor(box.h / 2))
        assert(not UIManager:isWidgetShown(actions) and UIManager:getTopmostVisibleWidget() == books,
            "Book action did not return to the same book page")
        assert(books.main_content[2].item.checked_func() == checked, "Book action did not update its row")
    end
    tapBookAction("deselect_page", false)
    tapBookAction("select_only", true)
    tapBookAction("deselect_page", false)
    tapBookAction("select_page", true)
    book_actions = openBookActions()
    UIManager:close(widget)
    assert(not UIManager:isWidgetShown(books) and not UIManager:isWidgetShown(book_actions),
        "The book menu or book filter outlived Vocabulary")
    reader:handleEvent(Event:new("ShowVocabBuilder"))
    widget = UIManager:getTopmostVisibleWidget()
    assert(widget._view_mode == "list")
    return widget
end
