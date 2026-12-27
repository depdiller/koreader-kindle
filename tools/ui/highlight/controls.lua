local Device = require("device")
local Size = require("ui/size")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local screen = Device.screen

return function(reader, point, output, repaint)
    local function find_word(label, top, bottom, optional)
        for y = top or 8, bottom or math.min(300, screen:getHeight() / 3), 8 do
            for x = 8, math.min(300, screen:getWidth() / 2), 8 do
                local position = Geom:new{ x = x, y = y }
                local page = reader.view:screenToPageTransform(position)
                local word = page and reader.document:getWordFromPosition(page, true)
                if word and word.word == label then return position end
            end
        end
        if not optional then error("Could not locate fixture word " .. label) end
    end

    point = point or find_word("Reader")

    local function gesture(name, pos)
        UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = pos, time = time.now() }))
    end

    local function tap(x, y)
        gesture("tap", Geom:new{ x = x, y = y })
    end

    local function tapButton(box)
        tap(box.x + math.floor(box.w / 2), box.y + 2)
    end

    local function select_word()
        gesture("hold", point)
        local highlight = reader.highlight
        local selected = highlight.selected_text and highlight.selected_text.text
        assert(selected == "Reader", "Expected Reader, selected " .. tostring(selected))
        gesture("hold_release", point)
        return assert(highlight.highlight_dialog, "Highlight dialog did not open")
    end

    local function selectionSideMargin()
        return math.ceil(screen:getWidth() * 0.03)
    end

    local function checkBounds(box, label)
        assert(box.y >= 0 and box.w > 0 and box.h > 0 and box.y + box.h <= screen:getHeight(),
            label .. " is off screen: " .. tostring(box))
        local margin = selectionSideMargin()
        local right = screen:getWidth() - box.x - box.w
        assert(box.x >= margin and right >= margin,
            string.format("%s needs at least %d px on both sides (left %d, right %d)", label, margin, box.x, right))
    end

    local function checkNextTo(box, trigger, label)
        local dx = math.max(box.x - trigger.x - trigger.w, trigger.x - box.x - box.w, 0)
        local dy = math.max(box.y - trigger.y - trigger.h, trigger.y - box.y - box.h, 0)
        local gap = Size.padding.small + Size.border.window + math.max(Size.padding.button, Size.span.vertical_default)
        gap = gap + require("kindle_action_layout").frameClearance()
        local cx, cy = trigger.x + trigger.w / 2, trigger.y + trigger.h / 2
        local aligned_x = box.x <= cx and cx <= box.x + box.w
        local aligned_y = box.y <= cy and cy <= box.y + box.h
        assert((aligned_x and dy <= gap) or (aligned_y and dx <= gap),
            string.format("%s did not open next to its trigger: %s vs %s (gap %d)", label, box, trigger, gap))
    end

    local function coveredSelection(box, lines)
        local area = 0
        for _, line in ipairs(lines) do
            local w = math.min(line.x + line.w, box.x + box.w) - math.max(line.x, box.x)
            local h = math.min(line.y + line.h, box.y + box.h) - math.max(line.y, box.y)
            area = area + math.max(0, w) * math.max(0, h)
        end
        return area
    end

    local function checkClear()
        local highlight = reader.highlight
        assert(not highlight.highlight_dialog and not highlight.selected_text and not highlight.hold_pos,
            "Closing the selection menu left the selection active")
    end

    local function checkTargets(dialog, geometry)
        local minimum = math.ceil(9.6 * (Device.display_dpi or screen:getDPI()) / 25.4)
        for row, specs in ipairs(dialog.buttons) do
            for index, spec in ipairs(specs) do
                local action = spec.icon or spec.text
                local button = dialog.buttontable.buttons_layout[row][index]
                local b = button.dimen
                if geometry then geometry:write(string.format("%s\t%d\t%d\t%d\t%d\n", action, b.x, b.y, b.w, b.h)) end
                assert(b.w >= minimum and b.h >= minimum, "Touch target too small: " .. action)
                assert(not button.did_truncation_tweaks, "Reduced or wrapped label: " .. action)
            end
        end
    end

    local function checkActionHit(spec, button)
        local callback = spec.callback
        local called = 0
        spec.callback = function() called = called + 1 end
        local box = button.dimen
        tap(box.x + 2, box.y + 2)
        tap(box.x + box.w - 3, box.y + box.h - 3)
        spec.callback = callback
        assert(called == 2, "Tap near a corner of the action did not hit: " .. (spec.icon or spec.text))
    end

    local function measureSelection(selection, dialog, filename, trigger)
        local box = dialog:getContentSize()
        local bounds = Geom.boundingBox(selection.sboxes)
        checkBounds(box, filename)
        screen:shot(output .. "/" .. filename .. ".png")
        local report = assert(io.open(output .. "/" .. filename .. "-anchor.tsv", "w"))
        report:write("part\tx\ty\tw\th\n")
        for _, entry in ipairs({ {"selection", bounds}, {"dialog", box} }) do
            local r = entry[2]
            report:write(string.format("%s\t%d\t%d\t%d\t%d\n", entry[1], r.x, r.y, r.w, r.h))
        end
        if trigger then
            report:write(string.format("trigger\t%d\t%d\t%d\t%d\n", trigger.x, trigger.y, trigger.w, trigger.h))
        end
        report:close()
        return box, bounds
    end

    local function checkSubmenu(parent, selection, name)
        local submenu = UIManager:getTopmostVisibleWidget()
        assert(submenu and submenu ~= parent, name .. " did not open")
        assert(reader.highlight.highlight_dialog == parent and UIManager:isWidgetShown(parent)
            and reader.highlight.selected_text == selection, name .. " replaced the panel or cleared the selection")
        local box = submenu:getContentSize()
        checkBounds(box, name)
        local root = parent:getContentSize()
        local separation = math.max(root.x - box.x - box.w, box.x - root.x - root.w,
            root.y - box.y - box.h, box.y - root.y - root.h)
        assert(separation >= require("kindle_action_layout").frameClearance(), name .. " merges with the main panel")
        return submenu
    end

    return {
        reader = reader,
        point = point,
        output = output,
        repaint = repaint,
        find_word = find_word,
        gesture = gesture,
        tap = tap,
        tapButton = tapButton,
        select_word = select_word,
        selectionSideMargin = selectionSideMargin,
        checkBounds = checkBounds,
        checkNextTo = checkNextTo,
        coveredSelection = coveredSelection,
        checkClear = checkClear,
        checkTargets = checkTargets,
        checkActionHit = checkActionHit,
        measureSelection = measureSelection,
        checkSubmenu = checkSubmenu,
    }
end
