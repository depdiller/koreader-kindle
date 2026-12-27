local Device = require("device")
local Event = require("ui/event")
local Size = require("ui/size")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")

local fixture = ...
local tap = fixture.controls.tap
local tapCenter = fixture.controls.tapCenter
local viewerAction = fixture.controls.viewerAction

return function(reader, widget, output, db_path, minimum)
    local db = SQ3.open(db_path)
    local answer = ("A long complete definition.\n"):rep(150) .. "The final sentence."
    local update = db:prepare("UPDATE vocabulary SET note = ? WHERE word = 'Reader'")
    update:bind(answer):step()
    update:close()
    db:close()
    widget:reloadItems()
    assert(widget._list_items[1].note == nil and widget._list_items[1].source == nil,
        "Words loaded the full definition or source into its list rows")
    UIManager:forceRePaint()
    local first_row = widget.main_content[2][1][1]
    local check = first_row[1].dimen
    local row_text = first_row[2][1][1]
    assert(row_text[1].text == "Reader" and row_text[3][1].text == widget._list_items[1].book_title,
        "Words should show the book below its headword")
    local x = check.x + widget.item_width - Size.padding.default - 1
    local y = check.y + math.floor(check.h / 2)
    -- The SDL profile has a D-pad. Paperwhite only uses the touch actions.
    local has_dpad = Device.hasDPad
    Device.hasDPad = function() return false end
    local touch_ok, touch_err = xpcall(function()
        tap(x, y)
        local touch_card = UIManager:getTopmostVisibleWidget()
        assert(touch_card.title == "Reader" and touch_card.text:find(answer, 1, true))
        assert(touch_card.button_table.layout == nil)
        UIManager:forceRePaint()
        tapCenter(touch_card.source_quote.dimen)
        local passage = assert(touch_card._book_passage, "The quote should open the book directly on a touch device")
        assert(UIManager:getTopmostVisibleWidget() == passage)
        passage:handleEvent(Event:new("Back"))
        assert(UIManager:getTopmostVisibleWidget() == touch_card)
        UIManager:close(touch_card)
        assert(UIManager:getTopmostVisibleWidget() == widget)
    end, debug.traceback)
    Device.hasDPad = has_dpad
    assert(touch_ok, touch_err)

    UIManager:forceRePaint()
    tap(x, y)
    local card = UIManager:getTopmostVisibleWidget()
    assert(card.title == "Reader" and card.text:find(answer, 1, true),
        "The far edge of the Words row did not open the complete definition")
    if Device:hasDPad() then
        assert(card.button_table.layout[2][1] == card.source_action, "The quote lost its D-pad focus")
    end
    UIManager:forceRePaint()
    Device.screen:shot(output .. "/vocabulary-card-details.png")
    local details_actions = {}
    for _, row in ipairs(card.button_table.buttons_layout) do
        for _, command in ipairs(row) do
            if command.text then details_actions[command.text] = command end
        end
    end
    assert(details_actions["Edit definition"].text_font_bold
        and card.source_action.frame.background ~= details_actions["Edit definition"].frame.background
        and not details_actions.Delete and not details_actions.Back)
    assert(card.schedule_widget.text == "Due now")
    assert(card.titlebar.labels[3] and card.schedule_widget == card.titlebar.labels[3][1]
        and card.titlebar.right_button.dimen.h >= minimum, "Card schedule or close control is hard to reach")
    local text_menu_trigger = card.titlebar.left_button
    local icon = text_menu_trigger.image.dimen
    local function openFormatMenu()
        UIManager:forceRePaint()
        local trigger = card.titlebar.left_button
        local box = trigger.dimen
        tap(box.x + trigger.padding_left + math.floor(trigger.width / 2),
            box.y + trigger.padding_top + math.floor(trigger.height / 2))
        UIManager:forceRePaint()
        return UIManager:getTopmostVisibleWidget()
    end
    local text_menu = openFormatMenu()
    assert(text_menu ~= card and not next(text_menu.movable.ges_events)
        and text_menu:getContentSize().y == icon.y + icon.h, "Text settings detached from the title-bar icon")
    for _, row in ipairs(text_menu.buttontable.buttons_layout) do
        local action = row[1]
        assert(action.dimen.h >= minimum and not action.text_font_bold and not action.did_truncation_tweaks,
            "Text settings menu has a small or truncated action")
    end
    Device.screen:shot(output .. "/vocabulary-card-format-menu.png")
    UIManager:close(card)
    assert(not UIManager:isWidgetShown(text_menu) and not widget._vocab_card,
        "Words kept the closed definition or its format menu")
    tap(x, y)
    card = UIManager:getTopmostVisibleWidget()
    text_menu = openFormatMenu()
    local font_box = assert(text_menu:getButtonById("font_size")).dimen
    tap(font_box.x + math.floor(font_box.w / 2), font_box.y + math.floor(font_box.h / 2))
    local font_editor = UIManager:getTopmostVisibleWidget()
    assert(getmetatable(font_editor) == require("ui/widget/spinwidget") and not UIManager:isWidgetShown(text_menu),
        "Font size did not replace the format menu with its editor")
    UIManager:close(card)
    assert(not UIManager:isWidgetShown(font_editor), "Font size editor outlived its text viewer")
    tap(x, y)
    card = UIManager:getTopmostVisibleWidget()
    viewerAction(card, "View in book").callback()
    local passage = assert(card._book_passage)
    UIManager:close(widget)
    assert(not UIManager:isWidgetShown(card) and not UIManager:isWidgetShown(passage),
        "Vocabulary closed while its card or book preview stayed open")
    reader:handleEvent(Event:new("ShowVocabBuilder"))
    widget = UIManager:getTopmostVisibleWidget()
    assert(widget._view_mode == "list")
    return widget
end
