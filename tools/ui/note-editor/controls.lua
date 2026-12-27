local Event = require("ui/event")
local Geom = require("ui/geometry")
local Key = require("device/key")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

return function(screen, record, shot)
    local function top()
        return UIManager:getTopmostVisibleWidget()
    end

    local function gesture(name, pos)
        UIManager:sendEvent(Event:new("Gesture", {ges = name, pos = pos, time = time.now()}))
        UIManager:forceRePaint()
    end

    local function center(box)
        return Geom:new{x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2)}
    end

    local function tap(button)
        gesture("tap", center(assert(button).dimen))
    end

    local function button(dialog, id, label)
        local buttons = dialog.button_table or dialog.buttontable or dialog
        local found = buttons:getButtonById(id)
        if found or not label then return found end
        for _, row in ipairs(buttons.buttons_layout) do
            for _, entry in ipairs(row) do
                if entry.text == label then return entry end
            end
        end
    end

    local function findWord(reader, word)
        for y = 12, math.floor(screen:getHeight() / 2), 6 do
            for x = 12, math.floor(screen:getWidth() * 0.7), 6 do
                local location = Geom:new{x = x, y = y}
                local page = reader.view:screenToPageTransform(location)
                local hit = page and reader.document:getWordFromPosition(page, true)
                if hit and hit.word == word then return location end
            end
        end
        error("Expected rendered word: " .. word)
    end

    local function hold(reader, point, word)
        gesture("hold", point)
        local selection = assert(reader.highlight.selected_text)
        assert(selection.text == word, "Wrong source at fixture coordinates: " .. selection.text)
        return selection
    end

    local function selectWord(reader, point, word)
        hold(reader, point, word)
        gesture("hold_release", point)
        return assert(reader.highlight.highlight_dialog)
    end

    local function chooseAction(menu, id, label, icon)
        local direct = button(menu, id, label)
        if direct then return direct end
        for _, row in ipairs(menu.buttontable.buttons_layout) do
            for _, entry in ipairs(row) do
                if entry.icon == icon then return entry end
            end
        end
    end

    local function addNote(reader, point, word)
        local menu = selectWord(reader, point, word)
        local action = chooseAction(menu, "add_book_note", "Add note…", "hl.note")
        if not action then
            tap(button(menu, "highlight_more", "More…") or button(menu, "highlight_more", "Book actions…"))
            action = chooseAction(assert(reader.highlight.highlight_dialog), "add_book_note", "Add note…", "hl.note")
        end
        tap(action)
    end

    local function stack()
        local widgets = {}
        for widget in UIManager:topdown_widgets_iter() do widgets[#widgets + 1] = widget end
        return widgets
    end

    local function sameStack(before)
        local after = stack()
        if #before ~= #after then return false end
        for i, widget in ipairs(before) do
            if after[i] ~= widget then return false end
        end
        return true
    end

    local function editor()
        for widget in UIManager:topdown_widgets_iter() do
            if widget._input_widget then return widget end
        end
        error("No visible editor")
    end

    local function observeEditor(route, expected, chars, frame)
        local dialog = editor()
        local input = dialog._input_widget
        local keyboard = input.keyboard
        local visible = dialog:isKeyboardVisible() and UIManager:isWidgetShown(keyboard)
        local before, cursor = dialog:getInputText(), input.charpos
        assert(before == expected and visible and input.focused,
            ("%s draft %q (expected %q), keyboard: %s, focus: %s"):format(route, before, expected, tostring(visible), tostring(input.focused)))
        -- Same event as text input from the device. It only changes a focused InputText.
        UIManager:sendEvent(Event:new("TextInput", chars))
        local after = dialog:getInputText()
        assert(after ~= before and #after == #before + #chars, "The focused editor did not consume typed text: " .. route)
        local keys = keyboard.dimen
        local panel = dialog.dialog_frame.dimen
        record(route, before, after, visible, input.focused, cursor, input.charpos,
            keys.x, keys.y, keys.w, keys.h, panel.x, panel.y, panel.w, panel.h)
        if frame then shot(frame) end
        return dialog, keyboard, after
    end

    local function finishEditor(reader, route, action, dialog, keyboard, before, owner, position)
        if action == "back" then
            -- The virtual keyboard gets first Back. The next Back dismisses the editor.
            UIManager:sendEvent(Event:new("KeyPress", Key:new("Back", {})))
            record(route .. "-back", UIManager:isWidgetShown(dialog), dialog:isKeyboardVisible(), dialog:getInputText())
            if UIManager:isWidgetShown(dialog) then UIManager:sendEvent(Event:new("KeyPress", Key:new("Back", {}))) end
        elseif action == "save" then
            tap(button(dialog, "save", "Save note"))
        else
            tap(button(dialog, "close"))
        end
        UIManager:forceRePaint()
        local same = sameStack(before)
        local restored = top() == owner
        local input_left, keyboard_left = UIManager:isWidgetShown(dialog), UIManager:isWidgetShown(keyboard)
        assert(same and restored and not input_left and not keyboard_left and reader.rolling.xpointer == position,
            "Editor did not restore its previous surface, stack or location: " .. route)
        record(route .. "-close", action, restored, same, input_left, keyboard_left,
            reader.rolling.current_page, reader.rolling.xpointer, #reader.annotation.annotations)
    end

    local function noteItems(reader, event)
        for index, item in ipairs(reader.annotation.annotations) do
            record(event, index, item.text, item.note, item.drawer, item.pos0, item.pos1)
        end
    end

    return {
        top = top,
        gesture = gesture,
        center = center,
        tap = tap,
        button = button,
        findWord = findWord,
        hold = hold,
        selectWord = selectWord,
        chooseAction = chooseAction,
        addNote = addNote,
        stack = stack,
        sameStack = sameStack,
        observeEditor = observeEditor,
        finishEditor = finishEditor,
        noteItems = noteItems,
    }
end
