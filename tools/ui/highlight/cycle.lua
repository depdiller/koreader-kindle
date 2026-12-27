local Button = require("ui/widget/button")
local DataStorage = require("datastorage")
local Size = require("ui/size")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local Device = require("device")
local screen = Device.screen

local directory = assert(os.getenv("KINDLE_UI_DIR")) .. "/highlight/"
local rangeChecks = dofile(directory .. "ranges.lua")
local checkAnchors = dofile(directory .. "anchors.lua")
local checkPagination = dofile(directory .. "pagination.lua")
local checkLongLabels = dofile(directory .. "long-labels.lua")

return function(controls, cycle, menu, metrics, expected_icons, expected_labels)
    local reader, point, output, repaint = controls.reader, controls.point, controls.output, controls.repaint
    local tap, tapButton, select_word = controls.tap, controls.tapButton, controls.select_word
    local checkBounds, checkNextTo, checkClear = controls.checkBounds, controls.checkNextTo, controls.checkClear
    local checkTargets, checkActionHit = controls.checkTargets, controls.checkActionHit
    local measureSelection, checkSubmenu = controls.measureSelection, controls.checkSubmenu
    local highlight = reader.highlight
    if cycle == 1 then
        UIManager:forceRePaint()
        screen:shot(output .. "/highlight-reader-before.png")
    end
    local started = time.now()
    local dialog = select_word()
    assert(UIManager:getTopmostVisibleWidget() == dialog, "Another widget covers the highlight menu")
    repaint("open")
    local render_ms = time.to_ms(time.now() - started)
    local box = dialog:getContentSize()
    checkBounds(box, "Highlight menu")
    if cycle == 1 then
        local selection_bounds
        box, selection_bounds = measureSelection(highlight.selected_text, dialog, "highlight")
        local geometry = assert(io.open(output .. "/geometry.tsv", "w"))
        geometry:write("word_x\tword_y\tdialog_x\tdialog_y\tdialog_w\tdialog_h\n")
        geometry:write(string.format("%d\t%d\t%d\t%d\t%d\t%d\n", point.x, point.y, box.x, box.y, box.w, box.h))
        geometry:close()
        assert(box:notIntersectWith(selection_bounds), "Highlight menu covers the selected word")
        local gap = math.max(box.y - selection_bounds.y - selection_bounds.h,
            selection_bounds.y - box.y - box.h)
        assert(gap >= 0 and gap <= Size.padding.small,
            ("Highlight menu is detached from the selected word: %d px"):format(gap))
    end
    tap(point.x, point.y)
    repaint("close")
    assert(not UIManager:isWidgetShown(dialog) and not highlight._popup_visible)
    checkClear()
    if cycle == 1 then
        screen:shot(output .. "/highlight-reader-after.png")
    end

    if menu == "defaults" then
        local root = select_word()
        repaint("repeat-menu")
        local trigger = root:getButtonById("highlight_ai").dimen
        repaint("repeat-ai", function() tapButton(trigger) end)
        local child = checkSubmenu(root, highlight.selected_text, "Repeated AI submenu")
        repaint("repeat-close-root", function() UIManager:close(root) end)
        assert(not UIManager:isWidgetShown(child)
            and not root.highlight_submenu, "Closing the main panel left the AI menu")
        checkClear()
    end


    if cycle == 1 then
        local ranges = rangeChecks(controls, menu, expected_icons)
        local long_box, long_bounds = ranges.checkLongSelection()
        local icons = {}
        for _, row in ipairs(dialog.buttons) do
            for _, action in ipairs(row) do
                if action.icon and action.id ~= "highlight_ai" then icons[#icons + 1] = action.icon end
            end
        end
        assert(table.concat(icons, ",") == table.concat(expected_icons, ","), "Book actions are out of order")
        if math.max(long_bounds.y, screen:getHeight() - long_bounds.y - long_bounds.h)
                >= long_box.h + 2 * Size.padding.small then
            assert(long_box:notIntersectWith(long_bounds), "Menu obscures the long selection despite available space")
        end

        local shown = select_word()
        repaint("commands")
        local buttons_geometry = assert(io.open(output .. "/highlight-buttons.tsv", "w"))
        buttons_geometry:write("action\tx\ty\tw\th\n")
        checkTargets(shown, buttons_geometry)
        buttons_geometry:close()
        for i, row in ipairs(shown.buttons) do
            for j, spec in ipairs(row) do
                if spec.icon and spec.icon:match("^hl%.") then
                    local button = shown.buttontable.buttons_layout[i][j]
                    local icon = button.label_widget:getSize()
                    assert(icon.w == Button.icon_width and icon.h == Button.icon_height,
                        "Book action differs from the native icon size: " .. spec.icon)
                    if row[j + 1] and (row[j + 1].icon or row[j + 1].id == "highlight_ai") then
                        assert(spec.no_vertical_sep, "A compact toolbar control has a visible divider")
                    end
                end
            end
        end
        local grid = shown.buttontable.buttons_layout
        local first_icon_row = 1
        while not grid[first_icon_row][1].icon do first_icon_row = first_icon_row + 1 end
        local first = grid[first_icon_row][1].dimen
        for row, buttons in ipairs(grid) do
            for index, button in ipairs(buttons) do
                if button.icon then
                    local cell = button.dimen
                    assert(math.abs(cell.w - first.w) <= 1 and cell.h == first.h
                        and cell.x == grid[first_icon_row][index].dimen.x, "Selection icons do not share the same grid")
                    assert(button.label_widget.file == DataStorage:getDataDir() .. "/icons/" .. button.icon .. ".svg",
                        "Missing custom icon file " .. button.icon)
                    checkActionHit(shown.buttons[row][index], button)
                end
            end
        end
        local selection = highlight.selected_text
        local ai = assert(shown.buttontable:getButtonById("highlight_ai"))
        local ai_box = ai.dimen
        assert(ai.icon == "hl.ai" and ai_box.w <= shown:getContentSize().w,
            "The AI trigger should use the toolbar stroke and fit its icon slot")
        if menu == "defaults" then
            assert(type(highlight._highlight_buttons["12_generate_qr_code"]) == "function",
                "The full profile should load QR Clipboard to exercise the selection toolbar")
        end
        assert(#grid == 1 and #grid[1] == #expected_icons + 1 and ai_box.y == first.y
            and ai_box.h == first.h and ai_box.w == first.w,
            "The toolbar should show only the six book actions and AI in one row")
        assert(grid[1][#grid[1] - 1].icon == "hl.dict" and grid[1][#grid[1]] == ai,
            "Dictionary should sit immediately left of AI")
        repaint("ai-menu", function() tapButton(ai_box) end)
        local submenu = checkSubmenu(shown, selection, "AI submenu")
        local menu_box = submenu:getContentSize()
        checkBounds(menu_box, "AI menu")
        assert(menu_box.w < shown:getContentSize().w, "AI submenu is wider than the main bar")
        checkNextTo(menu_box, ai_box, "AI submenu")
        assert(menu_box:notIntersectWith(Geom.boundingBox(selection.sboxes)), "AI submenu covers selected text")
        screen:shot(output .. "/highlight-ai.png")
        checkTargets(submenu)
        local next_label = 1
        for row, actions in ipairs(submenu.buttons) do
            for column, spec in ipairs(actions) do
                if expected_labels[next_label] and spec.text == expected_labels[next_label] then
                    checkActionHit(spec, submenu.buttontable.buttons_layout[row][column])
                    next_label = next_label + 1
                end
            end
        end
        assert(next_label > 1, "The AI menu omitted or reordered the standard actions")
        assert(not submenu:getButtonById("highlight_more_ai") and not shown:getButtonById("highlight_more")
            and not shown:getButtonById("extend_book_selection"), "Obsolete menus or Select survived")
        repaint("ai-dismiss", function() tapButton(ai_box) end)
        assert(highlight.highlight_dialog == shown and UIManager:getTopmostVisibleWidget() == shown
            and highlight.selected_text == selection, "Tap on the parent should return to selection actions")
        repaint("ai-reopen", function() tapButton(ai_box) end)
        local pending = checkSubmenu(shown, selection, "Reopened AI submenu")
        UIManager:close(shown)
        assert(not UIManager:isWidgetShown(pending), "Closing the main panel stranded the AI submenu")
        checkClear()
        repaint("direct-close")
        ranges.checkSavedHighlight()
        checkAnchors(controls, menu)
        if menu == "defaults" then
            checkPagination(controls)
            checkLongLabels(controls)
        end
    end

    local proc = assert(io.open("/proc/self/status", "r"))
    local rss = assert(proc:read("*a"):match("VmRSS:%s+(%d+)"), "VmRSS unavailable")
    proc:close()
    metrics:write(string.format("%d\t%.3f\t%s\t%.2f\n", cycle, render_ms, rss, collectgarbage("count")))
    metrics:flush()
end
