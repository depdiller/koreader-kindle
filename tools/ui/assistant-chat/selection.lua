local UIManager, Event, Geom, time, tapButton = ...

local function openMatchingCard(note)
    local card = UIManager:getTopmostVisibleWidget()
    while assert(card.item, "The Vocabulary card did not open").note ~= note do
        assert(card.next_card and card.next_card.enabled, "Missing Vocabulary card: " .. note)
        tapButton(card.next_card)
        card = UIManager:getTopmostVisibleWidget()
    end
    return card
end

local function selectDefinition(viewer, selected)
    local scroll = viewer.scroll_text_w
    local first, last
    if scroll.htmlbox_widget then
        local html = scroll.htmlbox_widget
        local page = html.document:openPage(html.page_number)
        local lines = page:getPageText()
        page:close()
        local words = {}
        for word in selected:gmatch("%S+") do words[#words + 1] = word end
        local function center(word)
            return Geom:new{
                x = html.dimen.x + math.floor((word.x0 + word.x1) / 2),
                y = html.dimen.y + math.floor((word.y0 + word.y1) / 2),
            }
        end
        for _, line in ipairs(lines) do
            for start = 1, #line - #words + 1 do
                local matched = true
                for index, word in ipairs(words) do
                    if line[start + index - 1].word ~= word then matched = false break end
                end
                if matched then first, last = center(line[start]), center(line[start + #words - 1]) break end
            end
            if first then break end
        end
    else
        local widget = assert(scroll.text_widget)
        local start, finish = assert(widget.text:find(selected, 1, true))
        local split = require("util").splitToChars
        local function center(byte)
            local index = #split(widget.text:sub(1, byte - 1)) + 1
            local x, y = widget:_getXYForCharPos(index)
            return Geom:new{
                x = widget.dimen.x + x + 1,
                y = widget.dimen.y + y + math.floor(widget.line_height_px / 2),
            }
        end
        first, last = center(start + 1), center(finish - 1)
    end
    assert(first and last, "Missing definition fixture: " .. selected)
    UIManager:sendEvent(Event:new("Gesture", { ges = "hold", pos = first, time = time.now() }))
    UIManager:sendEvent(Event:new("Gesture", { ges = "hold_pan", pos = last, time = time.now() }))
    UIManager:sendEvent(Event:new("Gesture", { ges = "hold_release", pos = last, time = time.now() }))
    UIManager:forceRePaint()
    local menu = assert(viewer._text_selection_popup, "The answer selection did not open")
    local minimum = require("kindle_action_layout").target()
    local table_width = menu.buttontable.width
    for _, row in ipairs(menu.buttontable.buttons_layout) do
        local first, last = row[1].dimen, row[#row].dimen
        assert(last.x + last.w - first.x == table_width, "Selection row does not fill the popup")
        for _, button in ipairs(row) do
            local dimen = button.dimen
            assert(dimen.w >= minimum and dimen.h >= minimum, "Selection action touch target is too small")
            assert(math.abs(dimen.w - first.w) <= 1, "Selection actions have unequal column widths")
            if button.image then
                local icon = button.image.dimen
                assert(math.abs((dimen.x + dimen.w / 2) - (icon.x + icon.w / 2)) <= 1,
                    "Selection icon is off center")
            end
        end
    end
    return assert(menu:getButtonById("save_definition"), "The selection has no Save as definition command")
end

return openMatchingCard, selectDefinition
