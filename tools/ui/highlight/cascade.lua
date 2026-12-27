local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local screen = Device.screen

return function(controls, expected_labels, finish)
    local reader, output, repaint, tap = controls.reader, controls.output, controls.repaint, controls.tap
    local tapButton, select_word, checkClear = controls.tapButton, controls.select_word, controls.checkClear
    local checkSubmenu = controls.checkSubmenu

    local function checkOutsideCascade()
        local highlight = reader.highlight
        local root = select_word()
        repaint("cascade-open")
        repaint("cascade-ai", function() tapButton(root:getButtonById("highlight_ai").dimen) end)
        local ai = assert(UIManager:getTopmostVisibleWidget())
        local menu_bounds = { root:getContentSize(), ai:getContentSize() }
        local outside
        for _, corner in ipairs({
            { x = 8, y = 8 },
            { x = screen:getWidth() - 9, y = 8 },
            { x = 8, y = screen:getHeight() - 9 },
            { x = screen:getWidth() - 9, y = screen:getHeight() - 9 },
        }) do
            local probe = Geom:new{ x = corner.x, y = corner.y, w = 1, h = 1 }
            local overlaps = false
            for _, bounds in ipairs(menu_bounds) do
                overlaps = overlaps or bounds:intersectWith(probe)
            end
            if not overlaps then
                outside = corner
                break
            end
        end
        assert(outside, "No common outside tap for the selection and AI panels")
        repaint("cascade-outside", function() tap(outside.x, outside.y) end, true)
        assert(not UIManager:isWidgetShown(ai) and not UIManager:isWidgetShown(root),
            "An outside tap left the selection actions visible")
        checkClear()
        screen:shot(output .. "/cascade-outside.png")
    end

    local function checkToolbarDispatch()
        local highlight = reader.highlight
        local expected = {
            { "hl.search", "onHighlightSearch" },
            { "hl.lighten", "saveHighlightFormatted", true },
            { "hl.note", "addNote" },
            { "hl.copy", "clipboard" },
            { "hl.translate", "translate" },
            { "hl.dict", "lookupDict" },
        }
        local calls, restore = {}, {}
        local function replace(object, key, callback)
            local original = rawget(object, key)
            object[key] = callback
            restore[#restore + 1] = function() object[key] = original end
        end
        for _, action in ipairs(expected) do
            local command = action[2]
            if command ~= "clipboard" then
                replace(highlight, command, function(self, parameter)
                    assert(self == highlight)
                    calls[#calls + 1] = {command, self.selected_text.text, parameter}
                end)
            end
        end
        replace(Device, "hasClipboard", function() return true end)
        replace(Device.input, "setClipboardText", function(text)
            calls[#calls + 1] = {"clipboard", text}
        end)
        local log = assert(io.open(output .. "/highlight-dispatch.tsv", "w"))
        log:write("action\tcommand\tpayload\tparameter\n")
        local ok, err = xpcall(function()
            for i, action in ipairs(expected) do
                local dialog = select_word()
                UIManager:forceRePaint()
                local button = assert(dialog.buttontable.buttons_layout[1][i])
                assert(button.icon == action[1])
                tapButton(button.dimen)
                local received = assert(calls[i], "Toolbar did not invoke " .. action[2])
                assert(#calls == i and received[1] == action[2] and received[2] == "Reader" and received[3] == action[3],
                    "Toolbar dispatched the wrong selection or parameters for " .. action[1])
                log:write(table.concat({action[1], received[1], received[2], tostring(received[3])}, "\t") .. "\n")
                if UIManager:isWidgetShown(dialog) then UIManager:close(dialog) end
                highlight:clear()
                checkClear()
            end
            local dialog = select_word()
            UIManager:forceRePaint()
            local trigger = dialog:getButtonById("highlight_ai").dimen
            local selection = highlight.selected_text
            tapButton(trigger)
            local child = checkSubmenu(dialog, selection, "Toolbar AI dispatch")
            assert(child.buttons[1][1].text == expected_labels[1])
            log:write("hl.ai\tmenu\t" .. selection.text .. "\tnil\n")
            UIManager:close(dialog)
            checkClear()
        end, debug.traceback)
        log:close()
        for _, reset in ipairs(restore) do reset() end
        assert(ok, err)
    end

    local function checkRotatedCascade()
        local original_rotation, original_width = screen:getRotationMode(), screen:getWidth()
        local root = select_word()
        UIManager:forceRePaint()
        tapButton(root:getButtonById("highlight_ai").dimen)
        UIManager:forceRePaint()
        local ai = assert(UIManager:getTopmostVisibleWidget())
        UIManager:broadcastEvent(Event:new("SetRotationMode", (original_rotation + 1) % 4))
        UIManager:tickAfterNext(function()
            local ok, err = xpcall(function()
                assert(screen:getWidth() ~= original_width, "Selection cascade prevented viewport rotation")
                assert(not UIManager:isWidgetShown(root) and not UIManager:isWidgetShown(ai), "Viewport change left a stale selection menu")
                checkClear()
                UIManager:forceRePaint()
                screen:shot(output .. "/highlight-after-live-rotation.png")
            end, debug.traceback)
            finish(ok, err)
        end)
    end

    checkOutsideCascade()
    checkToolbarDispatch()
    checkRotatedCascade()
end
