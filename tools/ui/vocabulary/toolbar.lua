local Blitbuffer = require("ffi/blitbuffer")
local _ = require("gettext")
local Device = require("device")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")

local fixture = ...
local action_geometry = fixture.action_geometry
local baseline = fixture.baseline
local tap = fixture.controls.tap
local assertOnScreen = fixture.lookup.assertOnScreen
local checkMenuFrame = fixture.lookup.checkMenuFrame

local function checkDictionaryToolbar(popup, output, scene, saved)
    local toolbar = popup.button_table
    local vocab = assert(toolbar:getButtonById("vocabulary"))
    local more = toolbar:getButtonById("koa_dictionary_more")
    local ai = more or assert(toolbar:getButtonById("koa_dictionary_dictionary"))
    local minimum = math.ceil(9.6 * (Device.display_dpi or Device.screen:getDPI()) / 25.4)
    local metrics = assert(io.open(output .. "/dictionary-toolbar-" .. scene .. ".tsv", "w"))
    metrics:write("button\tx\ty\tw\th\tlabel-width\tlabel\n")
    for _, id in ipairs({ "prev_dict", "vocabulary", more and "koa_dictionary_more" or "koa_dictionary_dictionary", "next_dict" }) do
        local item = toolbar:getButtonById(id)
        if item then
            local box = item.dimen
            metrics:write(string.format("%s\t%d\t%d\t%d\t%d\t%d\t%s\n",
                id, box.x, box.y, box.w, box.h, item.label_widget:getSize().w, item.icon or item.text))
            assertOnScreen(box)
            assert(box.w >= minimum and box.h >= minimum, "Dictionary tap target smaller than 9.6 mm")
        end
    end
    metrics:close()
    assert(ai.text == _(more and "AI…" or "Dict AI") and not ai.did_truncation_tweaks)
    local vocab_label, ai_label = vocab.label_widget, ai.label_widget
    assert(vocab_label.face.size == ai_label.face.size and vocab_label.bold and not ai_label.bold
        and not ai_label:isTruncated(), "Dictionary Vocabulary and AI must share a size, with only Vocabulary bold")
    local navigable = toolbar:getButtonById("prev_dict") ~= nil
    if not baseline then
        local group = toolbar.container[#toolbar.container - 1]
        local row = toolbar.buttons_layout[#toolbar.buttons_layout]
        assert(group:getSize().w == toolbar.width, "Dictionary actions must fill the toolbar")
        for i = 2, #group, 2 do
            local line = group[i]
            local left, right = row[i / 2], row[i / 2 + 1]
            assert(right.dimen.x == left.dimen.x + left.dimen.w + toolbar.sep_width,
                "The visible divider must be the shared edge of the buttons")
            assert(line:getSize().w == toolbar.sep_width and line.background == Blitbuffer.COLOR_GRAY,
                "Neighboring Dictionary actions need a thin visible divider")
        end
    end
    assert(ai.align == "center" and vocab.align == "center", "Dictionary labels must use centered alignment")
    if not (more or navigable) then
        local row = toolbar.buttons[#toolbar.buttons]
        assert(#row == 2 and math.abs(vocab.dimen.w - ai.dimen.w) <= 1,
            "The two Dictionary actions should have equal cells")
        assert(ai.dimen.w - ai_label:getSize().w >= 2 * Size.padding.large,
            "The direct AI action needs space on either side of its label")
    end
    assert(vocab.text == _("Add to Vocabulary") and not vocab.did_truncation_tweaks)
    assert(vocab.label_container.dimen.w >= vocab.label_widget:getSize().w and not vocab.label_widget:isTruncated(),
        "The Vocabulary label lacks horizontal space")
    local center = vocab.dimen.x + vocab.frame._padding_left + vocab.label_container.dimen.w / 2
    assert(math.abs(center - (vocab.dimen.x + vocab.dimen.w / 2)) <= 1,
        "Vocabulary label is off the center of its button")
    assert(not not popup._vocabulary_badge_visible == not not saved, "In Vocabulary visibility is incorrect")
    if action_geometry then
        local row_index = #toolbar.buttons
        local ids = {}
        for i, spec in ipairs(toolbar.buttons[row_index]) do ids[i] = assert(spec.id) end
        action_geometry.check(output, "dictionary-" .. scene, toolbar.container[#toolbar.container - 1],
            ids, 0, scene == "single" and 1 or nil)
        if row_index > 1 then
            action_geometry.check(output, "dictionary-" .. scene .. "-upper",
                toolbar.container[#toolbar.container - 5], { "vocabulary" }, 0)
        end
    end
    return vocab, ai
end

local function checkReviewGeometry(words, output, scene, probe)
    if not action_geometry then return end
    local grades = words.layout[#words.layout]
    local panel = words.main_content[#words.main_content - 1][1]
    local row = panel[2]
    assert(row[1] == grades[1] and row[3] == grades[2], "Review geometry probe did not find the rating row")
    action_geometry.check(output, scene, row, { "again", "remembered" }, Size.padding.small, probe)
end

local function checkActionsMenu(popup, trigger, expected_ids, placement)
    local screen = Device.screen
    local box = popup.dict_frame.dimen
    tap(trigger.x + math.floor(trigger.w / 2), trigger.y + math.floor(trigger.h / 2))
    local menu = UIManager:getTopmostVisibleWidget()
    assert(menu ~= popup and popup.menu_opened[menu] and not menu.cropping_widget)
    UIManager:forceRePaint()
    local area = menu.movable.dimen
    assertOnScreen(area)
    checkMenuFrame(area, box)
    local gap = Size.padding.small
    local expected_x = trigger.x + math.floor((trigger.w - area.w) / 2)
    local frame_gap = require("kindle_action_layout").frameClearance()
    expected_x = math.max(box.x + frame_gap, math.min(expected_x, box.x + box.w - frame_gap - area.w))
    assert(area.x == expected_x, "AI actions must center on the actual trigger where space permits")
    local below = math.max(box.y + box.h + frame_gap, trigger.y + trigger.h + gap)
    placement = placement or (below + area.h <= screen:getHeight() - gap and "below" or "above")
    local distance = placement == "below" and area.y - trigger.y - trigger.h or trigger.y - area.y - area.h
    local max_gap = gap + frame_gap + Size.border.window + math.max(Size.padding.button, Size.span.vertical_default)
    assert(distance >= 0 and distance <= max_gap,
        ("AI actions did not open %s the trigger within %d px (gap %d px)"):format(placement, max_gap, distance))
    local minimum = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
    local i = 0
    for row_index, row in ipairs(menu.buttons) do
        assert(#row >= 1 and #row <= 2, "AI actions did not pack into one or two columns")
        for column_index, spec in ipairs(row) do
            i = i + 1
            assert(spec.id == "koa_dictionary_" .. expected_ids[i], "Action order changed")
            local button = menu:getButtonById(spec.id)
            if expected_ids[i] == "dictionary" then assert(button.text == _("Dict AI")) end
            if expected_ids[i] == "quick_define" then assert(button.text == _("Quick Define")) end
            assert(button.align == "center" and not button.did_truncation_tweaks
                and not button.label_widget:isTruncated(),
                ("AI action label in row %d, column %d lost centered alignment, size or visibility")
                    :format(row_index, column_index))
            assertOnScreen(button.dimen)
            assert(button.dimen.w >= minimum and button.dimen.h >= minimum)
        end
    end
    assert(i == #expected_ids, "Unexpected AI actions")
    return menu
end

return {
    checkDictionaryToolbar = checkDictionaryToolbar,
    checkReviewGeometry = checkReviewGeometry,
    checkActionsMenu = checkActionsMenu,
}
