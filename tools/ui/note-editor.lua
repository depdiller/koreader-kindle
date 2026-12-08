local Device = require("device")
local Event = require("ui/event")
local FileManager = require("apps/filemanager/filemanager")
local Geom = require("ui/geometry")
local Key = require("device/key")
local ReaderUI = require("apps/reader/readerui")
local Translator = require("ui/translator")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local book = assert(os.getenv("KINDLE_FIRST_BOOK"))
local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local phase = assert(os.getenv("KINDLE_FIRST_BOOK_PHASE"))
local screen = Device.screen
local ledger = assert(io.open(output .. "/note-editor.tsv", phase == "open" and "w" or "a"))

local function record(event, ...)
    ledger:write(event)
    for i = 1, select("#", ...) do
        local value = tostring(select(i, ...))
        assert(not value:find("[\r\n\t]"))
        ledger:write("\t", value)
    end
    ledger:write("\n")
    ledger:flush()
end

local function shot(name)
    UIManager:forceRePaint()
    screen:shot(output .. "/" .. name .. ".png")
end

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

local function selectResultWord(widget)
    local x, y = widget:_getXYForCharPos(4)
    local point = Geom:new{x = widget.dimen.x + x + 1, y = widget.dimen.y + y + math.floor(widget.line_height_px / 2)}
    gesture("hold", point)
    gesture("hold_release", point)
end

local function checkResult(reader, point, route, page_stack, position)
    local word, answer = "Gateway", "Sample"
    local result
    if route == "dictionary" then
        local menu = selectWord(reader, point, word)
        local dictionary = reader.dictionary
        local original = rawget(dictionary, "startSdcv")
        local enabled = dictionary.enabled_dict_names
        dictionary.enabled_dict_names = {"Fixture"}
        dictionary.startSdcv = function() return {{dict = "Fixture", word = word, definition = answer}} end
        local ok, err = pcall(tap, chooseAction(menu, "lookup_book_selection", "Dictionary", "hl.dict"))
        dictionary.startSdcv = original
        dictionary.enabled_dict_names = enabled
        if not ok then error(err, 0) end
        result = top()
        assert(result.lookupword == word)
        selectResultWord(result.stw_widget.text_widget)
        tap(button(assert(result._definition_popup), "book_note"))
    elseif route == "translate" then
        selectWord(reader, point, word)
        local query = Trapper.dismissableRunInSubprocess
        Trapper.dismissableRunInSubprocess = function() return true, {{{answer, word}}, nil, "en"} end
        local ok, err = pcall(Translator._showTranslation, Translator, word, true, "en", "en", true)
        Trapper.dismissableRunInSubprocess = query
        if not ok then error(err, 0) end
        UIManager:forceRePaint()
        result = top()
        assert(result.context.original == word)
        tap(result.titlebar.left_button)
        tap(button(assert(result.child), "book_note"))
    else
        local selection = hold(reader, point, word)
        reader.highlight:clear()
        local Viewer = require("koassistant_chatgptviewer")
        result = Viewer:new{
            title = "Explain", text = answer, original_highlighted_text = word,
            selection_data = selection, render_markdown = false, _ui = reader,
            configuration = {document_path = reader.document.file, features = {}},
        }
        UIManager:show(result)
        UIManager:forceRePaint()
        selectResultWord(result.scroll_text_w.text_widget)
        tap(button(assert(result._text_selection_popup), "book_note"))
    end
    local dialog, keyboard = observeEditor(route, answer, "!", "editor-" .. route)
    local draft_index
    for index, item in ipairs(reader.annotation.annotations) do
        if item.text == word then
            assert(not draft_index and item.drawer == "none")
            draft_index = index
            record(route .. "-draft", index, item.text, item.note, item.drawer, item.pos0, item.pos1)
        end
    end
    assert(draft_index, "No draft annotation for " .. route)
    local previous = {result}
    for _, widget in ipairs(page_stack) do previous[#previous + 1] = widget end
    finishEditor(reader, route, "cancel", dialog, keyboard, previous, result, position)
    result:onClose()
    UIManager:forceRePaint()
    assert(top() == reader and sameStack(page_stack) and not reader.highlight.selected_text,
        "Closing " .. route .. " left an unexpected surface or selection")
end

local function work(reader)
    assert(reader.document.file == book and reader.rolling, "Expected the test EPUB")
    for name, loaded in pairs(require("userpatch").execution_status) do
        assert(loaded, "Patch failed to load: " .. name)
    end
    local proc = assert(io.open("/proc/self/stat"))
    local pid = assert(proc:read("*n"))
    proc:close()
    local rolling = reader.rolling
    record(phase, pid, rolling.current_page, rolling.xpointer)
    local annotations = reader.annotation.annotations
    if phase == "resume" then
        noteItems(reader, "reopened-note")
        shot("first-book-resume")
        reader:handleEvent(Event:new("GotoPage", 1))
        UIManager:forceRePaint()
        shot("marker-reopened")
        return
    end

    assert(phase == "open" and #annotations == 0)
    local position, page_stack = rolling.xpointer, stack()
    local point = findWord(reader, "Anchorage")
    reader.view.highlight.note_mark = "sideline"
    G_reader_settings:saveSetting("highlight_note_marker", "sideline")
    reader.view:setupNoteMarkPosition()
    shot("first-book")
    for _, name in ipairs({"first", "second"}) do
        addNote(reader, point, "Anchorage")
        local dialog, keyboard = observeEditor(name, "", name .. " note", "editor-" .. name)
        finishEditor(reader, name, "save", dialog, keyboard, page_stack, reader, position)
    end
    noteItems(reader, "created-note")
    local note_index = assert(reader.annotation:getItemIndex(annotations[1]))
    local mark = assert(reader.highlight:getHighlightVisibleBoxes(note_index)[1])
    record("marker", reader.view.note_mark_pos_x1, reader.view.note_mark_line_w, mark.x, mark.y, mark.w, mark.h)
    shot("marker-saved")

    gesture("tap", center(mark))
    local initial = top()
    assert(initial.annotation_item and initial.annotation_item.note)
    local next_button = button(initial, "next_note")
    assert(next_button.enabled, "Tapped range is not an intersection")
    tap(next_button)
    local selected = top()
    local item = assert(selected.annotation_item)
    assert(item ~= initial.annotation_item)
    local index = item == annotations[1] and 1 or 2
    record("intersection", initial.annotation_item.note, item.note, index, item.pos0, item.pos1)
    local selected_stack = stack()
    shot("note-before-save")
    tap(button(selected, "edit_book_note"))
    local dialog, keyboard = observeEditor("intersection-edit", item.note, " discard", "editor-intersection")
    finishEditor(reader, "intersection-edit", "back", dialog, keyboard, selected_stack, selected, position)
    tap(button(selected, "edit_book_note"))
    dialog, keyboard = observeEditor("intersection-save", item.note, " updated")
    tap(button(dialog, "save", "Save note"))
    UIManager:forceRePaint()
    local updated = top()
    local returned = updated.annotation_item == item
    local no_extra = sameStack(selected_stack)
    assert(returned and no_extra and not UIManager:isWidgetShown(dialog) and not UIManager:isWidgetShown(keyboard)
        and rolling.xpointer == position, "Save did not return to the selected note")
    record("intersection-save-close", "save", returned, no_extra, UIManager:isWidgetShown(dialog),
        UIManager:isWidgetShown(keyboard), rolling.current_page, rolling.xpointer, #annotations)
    -- BookNoteViewer reconciles its annotation after the repaint that exposes it.
    coroutine.yield()
    assert(top() == selected and sameStack(selected_stack), "The saved note changed its window or stack")
    local rendered = selected.scroll_text_w.text_widget
    assert(selected.text == item.note and rendered.text == item.note, "BOOK_NOTE_TEXT_STALE_AFTER_REPAINT")
    local text_box = rendered.dimen
    record("intersection-owner-text", selected.text, rendered.text, item.note,
        text_box.x, text_box.y, text_box.w, text_box.h)
    shot("note-after-save")
    tap(button(updated, "edit_book_note"))
    dialog, keyboard = observeEditor("intersection-reedit", item.note, " discard")
    finishEditor(reader, "intersection-reedit", "cancel", dialog, keyboard, selected_stack, selected, position)
    updated:onClose()
    UIManager:forceRePaint()
    assert(top() == reader)

    local result_word = findWord(reader, "Gateway")
    for _, route in ipairs({"dictionary", "translate", "assistant"}) do
        checkResult(reader, result_word, route, page_stack, position)
    end
    noteItems(reader, "saved-note")
    reader:handleEvent(Event:new("GotoPage", rolling.current_page + 1))
    assert(rolling.xpointer ~= position, "Fixture did not leave the annotation page")
    record("position-before-exit", rolling.current_page, rolling.xpointer)
    shot("first-book-turn")
end

local function expect(label, getWidget, ready)
    local deadline = time.now() + time.s(15)
    local function step()
        local ok, err = xpcall(function()
            local value = getWidget()
            if value and top() == value then
                ready(value)
            elseif time.now() < deadline then
                UIManager:scheduleIn(0.1, step)
            else
                error("Note editor route did not reach " .. label)
            end
        end, debug.traceback)
        if not ok then
            io.stderr:write(err .. "\n")
            UIManager:quit(1)
        end
    end
    UIManager:tickAfterNext(step)
end

local function library() return FileManager.instance end

local function resumeWithFixtureTimestamp(thread)
    local date = os.date
    os.date = function(format, timestamp)
        if format == "%Y-%m-%d %H:%M:%S" and not timestamp then timestamp = 1767268800 end
        return date(format, timestamp)
    end
    local ok, err = coroutine.resume(thread)
    os.date = date
    if not ok then error(err, 0) end
end

expect("library", library, function(manager)
    local chooser = assert(manager.file_chooser)
    for _, item in ipairs(chooser.item_table) do
        if item.path == book then
            chooser:onMenuSelect(item)
            expect("reader", function() return ReaderUI.instance end, function(reader)
                local thread = coroutine.create(function() work(reader) end)
                local function step()
                    resumeWithFixtureTimestamp(thread)
                    if coroutine.status(thread) ~= "dead" then
                        expect("Book note after Save", top, step)
                        return
                    end
                    reader:onHome()
                    expect("library after close", library, function()
                        ledger:close()
                        print("KINDLE_UI_TEST_OK")
                        UIManager:quit(0)
                    end)
                end
                step()
            end)
            return
        end
    end
    error("Test EPUB was not listed in the library")
end)
