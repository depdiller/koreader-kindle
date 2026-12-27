local Device = require("device")
local Event = require("ui/event")
local FileManager = require("apps/filemanager/filemanager")
local ReaderUI = require("apps/reader/readerui")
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

local directory = assert(os.getenv("KINDLE_UI_DIR")) .. "/note-editor/"
local controls = dofile(directory .. "controls.lua")(screen, record, shot)
local checkResult = dofile(directory .. "result-drafts.lua")(controls, record)
local top, gesture, center, tap = controls.top, controls.gesture, controls.center, controls.tap
local button, findWord, addNote, stack = controls.button, controls.findWord, controls.addNote, controls.stack
local sameStack, observeEditor, finishEditor = controls.sameStack, controls.observeEditor, controls.finishEditor
local noteItems = controls.noteItems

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
