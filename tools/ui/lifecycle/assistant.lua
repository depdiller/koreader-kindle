local Device = require("device")
local Event = require("ui/event")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")

local fixture = ...
local answer = fixture.answer
local checkClosed = fixture.checkClosed
local click = fixture.click
local complete = fixture.complete
local discardDraft = fixture.discardDraft
local findEditor = fixture.findEditor
local openBookNote = fixture.openBookNote
local output = fixture.output
local pendingPageRequest = fixture.pendingPageRequest
local point = fixture.point
local reader = fixture.reader
local selectText = fixture.selectText
local top = fixture.top

local function openAIResult(book, compact)
    local Viewer = require("koassistant_chatgptviewer")
    local history = require("koassistant_message_history"):new()
    history:addUserMessage("What is a lighthouse?")
    history:addAssistantMessage(answer)
    book.highlight:onHold(nil, { pos = point })
    local selected = assert(book.highlight.selected_text)
    book.highlight:clear()
    local function showResult()
        local viewer = Viewer:new{
            title = compact and "Quick Define" or "Explain",
            text = answer,
            original_history = history,
            original_highlighted_text = selected.text,
            selection_data = selected,
            render_markdown = false,
            _ui = book,
            configuration = {
                document_path = book.document.file,
                _rerun_action = { id = compact and "quick_define" or "explain" },
                features = { minimal_buttons = compact, note_content = "response" },
            },
            _recreate_func = function() showResult() end,
        }
        _G.ActiveChatViewer = viewer
        UIManager:show(viewer)
        UIManager:forceRePaint()
        return viewer
    end
    return showResult()
end

local function auditAI(event, ...)
    local metrics = assert(io.open(output .. "/ai-note-ownership.tsv", "a"))
    metrics:write(event)
    for index = 1, select("#", ...) do
        metrics:write("\t", tostring(select(index, ...)))
    end
    metrics:write("\n")
    metrics:close()
end

local function checkAIEditor(book, viewer, count, event)
    local editor = assert(findEditor(), "AI result did not open a Book note editor")
    local owns_editor = editor._kindle_dialog_owner == viewer
    local owns_result = viewer._kindle_dialog_owner == book
    local draft = #book.annotation.annotations - count
    local keyboard = assert(editor._input_widget.keyboard)
    local keyboard_visible = editor:isKeyboardVisible() and UIManager:isWidgetShown(keyboard)
    auditAI(event .. "-open", owns_editor, owns_result, draft, keyboard_visible)
    assert(draft == 1 and editor:getInputText() ~= "", "AI Book note did not create its draft")
    assert(keyboard_visible, "AI Book note keyboard did not open")
    if not (owns_editor and owns_result) then
        viewer:onClose()
        local editor_open = UIManager:isWidgetShown(editor)
        auditAI(event .. "-orphan", UIManager:isWidgetShown(viewer), editor_open,
            #book.annotation.annotations - count, UIManager:isWidgetShown(keyboard))
        assert(not editor_open, "AI_NOTE_OUTLIVES_RESULT")
        error("AI Book note lost its explicit result or document owner")
    end
    return editor, keyboard
end

local function checkAIClosed(book, result, editor, keyboard, count, event)
    auditAI(event .. "-close", UIManager:isWidgetShown(result), UIManager:isWidgetShown(editor),
        #book.annotation.annotations - count, UIManager:isWidgetShown(keyboard))
    checkClosed(result, "AI result")
    checkClosed(editor, "AI Book note editor")
    checkClosed(keyboard, "AI Book note keyboard")
    assert(#book.annotation.annotations == count, "Closing AI Book note kept its temporary annotation")
end

local function aiNoteCycle(nextStep)
    local count = #reader.annotation.annotations
    local quick_define = openAIResult(reader, true)
    click(quick_define.button_table, "dictionary_actions")
    UIManager:forceRePaint()
    click(quick_define._actions_menu, "save_destinations")
    UIManager:forceRePaint()
    if not findEditor() then click(quick_define._actions_menu, "book_note") end
    local editor, keyboard = checkAIEditor(reader, quick_define, count, "quick-define")
    quick_define:onClose()
    checkAIClosed(reader, quick_define, editor, keyboard, count, "quick-define")
    assert(top() == reader, "Closing a Quick Define draft did not return to the book")

    local viewer = openAIResult(reader, false)
    selectText(viewer.scroll_text_w.text_widget)
    local menu = assert(viewer._text_selection_popup)
    assert(menu:getButtonById("book_note")).callback()
    editor, keyboard = checkAIEditor(reader, viewer, count, "rotation")
    checkClosed(menu, "AI selection menu")
    local screen = Device.screen
    local original_mode = screen:getRotationMode()
    local rotated_mode = (original_mode + 1) % 4
    UIManager:broadcastEvent(Event:new("SetRotationMode", rotated_mode))
    assert(screen:getRotationMode() == rotated_mode, "Open AI editor prevented rotation")
    checkAIClosed(reader, viewer, editor, keyboard, count, "rotation")
    UIManager:scheduleIn(0.3, function()
        local ok, err = xpcall(function()
            local recreated = assert(_G.ActiveChatViewer)
            assert(recreated ~= viewer and top() == recreated, "Rotated AI result did not reopen")
            recreated:onClose()
            UIManager:broadcastEvent(Event:new("SetRotationMode", original_mode))
            assert(screen:getRotationMode() == original_mode and top() == reader)
            return nextStep()
        end, debug.traceback)
        if not ok then complete(ok, err) end
    end)
end

local function reloadBook()
    discardDraft()
    local note = openBookNote()
    click(note.button_table, "view_note_page")
    local preview = assert(note._book_passage)
    assert(UIManager:isWidgetShown(preview))
    reader:reloadDocument(function()
        checkClosed(note, "Previous book note")
        checkClosed(preview, "Previous page preview")
        assert(not preview.image and not pendingPageRequest(preview) and not preview.page_timeout,
            "Page preview retained resources after closing its document")
    end, true, function()
        UIManager:nextTick(function()
            local ok, err = xpcall(function()
                local new_reader = assert(ReaderUI.instance)
                assert(new_reader ~= reader and not reader.document)
                checkClosed(note, "Previous book note")
                checkClosed(preview, "Previous page preview")
                local count = #new_reader.annotation.annotations
                local result = openAIResult(new_reader, false)
                result:saveToNote()
                local editor, keyboard = checkAIEditor(new_reader, result, count, "reader-close")
                new_reader:onClose()
                checkAIClosed(new_reader, result, editor, keyboard, count, "reader-close")
                assert(not _G.ActiveChatViewer and not ReaderUI.instance)
                print("AI Book note owner, keyboard, rotation and document close passed")
            end, debug.traceback)
            complete(ok, err)
        end)
    end)
end

return aiNoteCycle, reloadBook
