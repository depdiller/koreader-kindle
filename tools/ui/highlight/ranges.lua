local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local Device = require("device")
local screen = Device.screen

return function(controls, menu, expected_icons)
    local reader, output, repaint = controls.reader, controls.output, controls.repaint
    local find_word, gesture, tapButton = controls.find_word, controls.gesture, controls.tapButton
    local select_word, selectionSideMargin = controls.select_word, controls.selectionSideMargin
    local checkBounds, checkNextTo = controls.checkBounds, controls.checkNextTo
    local coveredSelection, checkClear = controls.coveredSelection, controls.checkClear
    local checkTargets, measureSelection = controls.checkTargets, controls.measureSelection
    local checkSubmenu = controls.checkSubmenu

    local function checkLongSelection()
        local highlight = reader.highlight
        local start = find_word("Anchorage", 16, screen:getHeight() - 60)
        local height = screen:getHeight()
        local finish = find_word("Harbour", start.y + 8, height - 60, true)
            or find_word("The", math.max(start.y + 8, math.floor(height * 0.65)), height - 60)
        gesture("hold", start)
        gesture("hold_pan", finish)
        local selection = assert(highlight.selected_text)
        assert(#selection.sboxes >= 5 and selection.text:find("Anchorage", 1, true)
            and selection.sboxes[#selection.sboxes].y > start.y + height / 3,
            "Fixture did not drag through the long passage")
        gesture("hold_release", finish)
        local dialog = assert(highlight.highlight_dialog)
        repaint("long-selection")
        local box, bounds = measureSelection(selection, dialog, "highlight-long")

        local trigger = assert(dialog.buttontable:getButtonById("highlight_ai")).dimen
        repaint("long-ai", function() tapButton(trigger) end)
        local submenu = checkSubmenu(dialog, selection, "Long selection AI submenu")
        local menu_box = measureSelection(selection, submenu, "highlight-long-ai", trigger)
        if menu == "four-actions" then
            assert(coveredSelection(menu_box, selection.sboxes) == 0,
                "The three short AI actions fit without covering the long selection")
        end
        local edge = menu_box:copy()
        local margin = selectionSideMargin()
        edge.x = trigger.x + trigger.w / 2 > screen:getWidth() / 2 and screen:getWidth() - edge.w - margin or margin
        local shared = math.min(edge.x + edge.w, trigger.x + trigger.w) - math.max(edge.x, trigger.x)
        if edge:notIntersectWith(box) and shared >= math.ceil(math.min(edge.w, trigger.w) / 2) then
            assert(coveredSelection(menu_box, selection.sboxes) <= coveredSelection(edge, selection.sboxes),
                "AI submenu unnecessarily covers more of the long selection")
        end
        repaint("long-ai-dismiss", function() tapButton(trigger) end)
        local returned = assert(highlight.highlight_dialog)
        assert(returned == dialog and UIManager:getTopmostVisibleWidget() == dialog
            and highlight.selected_text == selection, "Dismissing AI discarded the long selection")
        UIManager:close(returned)
        checkClear()
        repaint("long-close")
        return box, bounds
    end

    local function checkSavedHighlight()
        local highlight = reader.highlight
        local dialog = select_word()
        local original_selection = highlight.selected_text
        local index = assert(highlight:saveHighlightFormatted(false))
        repaint("saved-highlight", function() UIManager:close(dialog) end)
        repaint("saved-highlight-editor", function() highlight:showHighlightDialog(index) end)
        local editor = UIManager:getTopmostVisibleWidget()
        assert(editor.name == "edit_highlight_dialog", "Saved highlight did not open its editor")
        local more = editor.buttontable.buttons_layout[1][6]
        assert(more.text == "…")
        repaint("saved-highlight-actions", function() tapButton(more.dimen) end)
        local actions = assert(highlight.highlight_dialog)
        local selection = highlight.selected_text
        local ai = assert(actions:getButtonById("highlight_ai"))
        local extend = assert(actions:getButtonById("extend_book_selection"))
        local geometry = assert(io.open(output .. "/saved-highlight-buttons.tsv", "w"))
        geometry:write("action\tx\ty\tw\th\n")
        checkTargets(actions, geometry)
        geometry:close()
        checkBounds(actions:getContentSize(), "Saved highlight actions")
        screen:shot(output .. "/saved-highlight.png")

        assert(ai.dimen.y == extend.dimen.y and math.abs(ai.dimen.w - extend.dimen.w) <= 1,
            "Extend and AI have unequal touch areas")
        local first, second = unpack(actions.buttons[#actions.buttons])
        assert(first.id == "extend_book_selection" and second.id == "highlight_ai" and not first.no_vertical_sep,
            "The text commands need a visible divider")
        local icons = actions.buttontable.buttons_layout[1]
        assert(#icons == #expected_icons and icons[1].dimen.x == extend.dimen.x
            and icons[#icons].dimen.x + icons[#icons].dimen.w == ai.dimen.x + ai.dimen.w,
            "The icon and label rows do not span the same width")
        for index, icon in ipairs(expected_icons) do
            assert(icons[index].icon == icon, "Saved highlight actions are out of order")
        end

        repaint("saved-highlight-ai", function() tapButton(ai.dimen) end)
        local child = checkSubmenu(actions, selection, "Saved highlight AI submenu")
        local child_box = measureSelection(original_selection, child, "saved-highlight-ai", ai.dimen)
        checkNextTo(child_box, ai.dimen, "Saved highlight AI submenu")
        local parent_box = actions:getContentSize()
        local margin = Size.padding.small + require("kindle_action_layout").frameClearance()
        if parent_box.y + parent_box.h + child_box.h + margin <= screen:getHeight() then
            assert(child_box.y >= parent_box.y + parent_box.h, "The AI submenu should open below with space")
        end
        repaint("saved-highlight-ai-close", function() tapButton(extend.dimen) end)
        assert(not UIManager:isWidgetShown(child) and UIManager:getTopmostVisibleWidget() == actions)
        repaint("saved-highlight-extend", function() tapButton(extend.dimen) end)
        assert(highlight.select_mode and highlight.highlight_idx == index and not UIManager:isWidgetShown(actions))
        repaint("saved-highlight-delete", function()
            highlight.select_mode = false
            highlight:deleteHighlight(index)
        end)
        checkClear()
    end

    return {
        checkLongSelection = checkLongSelection,
        checkSavedHighlight = checkSavedHighlight,
    }
end
