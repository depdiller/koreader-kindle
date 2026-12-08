local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local Event = require("ui/event")
local PathChooser = require("ui/widget/pathchooser")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local time = require("ui/time")

local function top()
    return UIManager:getTopmostVisibleWidget()
end

local function findButton(dialog, label)
    local buttons = assert(dialog.buttontable or dialog.button_table, "Dialog has no button table: " .. label)
    for _, row in ipairs(buttons.buttons_layout) do
        for _, button in ipairs(row) do
            if button.text == label then return button end
        end
    end
    error("Missing button: " .. label)
end

local function write(path, text)
    local file = assert(io.open(path, "wb"))
    assert(file:write(text))
    assert(file:close())
end

local function read(path)
    local file = assert(io.open(path, "rb"))
    local text = assert(file:read("*a"))
    assert(file:close())
    return text
end

local function listFiles(directory)
    local files = {}
    for name in lfs.dir(directory) do
        if name ~= "." and name ~= ".." then files[#files + 1] = name end
    end
    table.sort(files)
    return table.concat(files, ",")
end

return function(reader, output, finish, assertStockProfile, tap)
    local Browser = require("koassistant_chat_history_dialog")
    local History = require("koassistant_chat_history_manager")
    local Notebook = require("koassistant_notebook")
    local Export = require("koassistant_export")
    local screen = Device.screen
    local rotation = screen:getRotationMode()
    local rotation_case = os.getenv("KINDLE_STANDALONE_HISTORY_ROTATION")
    local first_book = reader.document.file
    local second_book = output .. "/Other fixture book.txt"
    local title, book_title, author = "Harbour history", "Origin Harbour", "Archive Author"
    local question = "Which record documents the entrance to the harbour?"
    local paragraph = "The outer harbour uses a chart kept beside the north entrance."
    local answer = ("\n\n" .. paragraph):rep(30):sub(3) .. "\n\nEnd of the local answer."
    local draft = "Unsent harbour reply"
    local timestamp = 1704164645
    local id = "harbour-export-fixture"
    local other_id = "other-fixture"
    local history = History:new()
    local config = { features = {
        export_style = "markdown", export_save_directory = "ask",
        history_copy_content = "ask", notebook_content_format = "response",
    } }
    local export_dir = output .. "/standalone-history-export"
    assert(lfs.mkdir(export_dir))
    local filename = Export.getFilename(book_title, title, timestamp, "md", false)
    local stem = assert(filename:match("(.+)%.md$"))
    local previous_path, retry_path = export_dir .. "/" .. filename, export_dir .. "/" .. stem .. "_2.md"
    local report = assert(io.open(output .. "/standalone-history.tsv", "wb"))
    report:write("event\tvalue\n")
    local worker
    local function record(event, value)
        assert(report:write(event, "\t", tostring(value), "\n"))
        assert(report:flush())
    end

    local function shot(name)
        UIManager:forceRePaint()
        screen:shot(output .. "/standalone-history-" .. name .. ".png")
    end

    local function resume()
        local ok, err = coroutine.resume(worker)
        if not ok or coroutine.status(worker) == "dead" then
            assert(report:close())
            if not ok then err = debug.traceback(worker, tostring(err)) end
            finish(ok, err)
        end
    end

    local function await(predicate, message)
        local deadline = time.now() + time.s(5)
        while not predicate() do
            assert(time.now() < deadline, message)
            UIManager:scheduleIn(0.03, resume)
            coroutine.yield()
        end
        UIManager:forceRePaint()
    end

    local function letViewerScroll()
        local ready
        UIManager:scheduleIn(0.15, function() ready = true end)
        await(function() return ready end, "The loaded conversation did not finish drawing")
    end

    local function choose(dialog, label)
        assert(dialog and UIManager:isWidgetShown(dialog), "Expected menu for " .. label)
        tap(findButton(dialog, label))
    end

    local function dismiss(message)
        for notice in UIManager:topdown_widgets_iter() do
            if notice.timeout and notice.text and notice.text:find(message, 1, true) then
                UIManager:close(notice)
                UIManager:forceRePaint()
                return message
            end
        end
        error("Missing status: " .. message)
    end

    local function switchBook(current, path)
        current:switchDocument(path)
        await(function()
            local instance = ReaderUI.instance
            return instance and instance.document and instance.document.file == path and top() == instance
        end, "Fixture book did not reopen")
        assertStockProfile()
        return ReaderUI.instance
    end

    local function selectSession(active_reader, path)
        Browser:closeAllDialogs()
        Browser:showChatHistoryBrowser(active_reader, path, history, config)
        local menu = assert(Browser.current_menu, "No history screen for the document")
        UIManager:forceRePaint()
        for _, item in ipairs(menu.item_table) do
            if item.text:find(title, 1, true) then
                assert(item.mandatory == "fixture-model • 2")
                menu:onMenuSelect(item)
                UIManager:forceRePaint()
                assert(Browser.current_options_dialog.title:find(title, 1, true))
                return menu
            end
        end
        error("Original session missing from History")
    end

    local function exportMenu()
        choose(Browser.current_options_dialog, "Export")
        assert(Browser.current_options_dialog.title == "Export Content")
        choose(Browser.current_options_dialog, "Full (metadata + chat)")
        assert(Browser.current_options_dialog.title == "Export Chat")
        return Browser.current_options_dialog
    end

    local function pickFolder(active_reader)
        selectSession(active_reader, first_book)
        choose(exportMenu(), "Save to File")
        local picker = assert(top())
        assert(getmetatable(picker) == PathChooser, "Export did not show a native folder picker")
        picker:changeToPath(export_dir)
        for _, item in ipairs(picker.item_table) do
            assert(item.path ~= previous_path, "Folder picker lists an existing export file")
        end
        picker:onMenuHold({ path = export_dir })
        UIManager:forceRePaint()
        return picker, assert(picker.button_dialog)
    end

    worker = coroutine.create(function()
        G_reader_settings:saveSetting("chat_storage_version", 2)
        write(second_book, "Another book with independent chat history.")
        write(previous_path, "Existing standalone export\n")
        assert(history:saveChatToDocSettings(reader, {
            id = id, document_path = first_book, title = title, book_title = book_title, book_author = author,
            timestamp = timestamp, model = "fixture-model", tags = { "harbour", "local" },
            original_highlighted_text = "Chart from the original book.",
            metadata = { original_highlighted_text = "Chart from the original book." },
            messages = { { role = "user", content = question }, { role = "assistant", content = answer } },
        }))
        assert(history:saveChatToDocSettings(nil, {
            id = other_id, document_path = second_book, title = "Other history", book_title = "Other Book",
            timestamp = timestamp, messages = { { role = "assistant", content = "Unrelated answer." } },
        }))

        selectSession(reader, first_book)
        shot("entry")
        record("entry-title", title)
        choose(Browser.current_options_dialog, "Continue Chat")
        local viewer = assert(Browser.current_chat_viewer, "History did not reload the saved conversation")
        assert(top() == viewer and viewer.configuration.document_path == first_book
            and viewer.text:find(paragraph, 1, true) and viewer.text:find("End of the local answer.", 1, true))
        letViewerScroll()
        record("loaded-book", book_title)
        tap(assert(viewer.button_table:getButtonById("ask_another_question")))
        local reply = assert(viewer._reply_dialog)
        reply:setInputText(draft, true)
        choose(reply, "Cancel")
        assert(viewer.reply_draft == draft)
        tap(assert(viewer.button_table:getButtonById("ask_another_question")))
        reply = assert(viewer._reply_dialog)
        assert(reply:getInputText() == draft)
        shot("draft")
        if rotation_case == "draft" then
            local cursor = 8
            reply._input_widget:moveCursorToCharPos(cursor)
            assert(reply:isKeyboardVisible())
            local function rotate(current, mode)
                UIManager:broadcastEvent(Event:new("SetRotationMode", mode))
                await(function()
                    return Browser.current_chat_viewer and Browser.current_chat_viewer ~= current
                end, "History Viewer did not recreate after rotation")
                letViewerScroll()
                return Browser.current_chat_viewer
            end
            local recreated = rotate(viewer, (rotation + 1) % 4)
            local reopened = recreated._reply_dialog ~= nil
            local actual = reopened and recreated._reply_dialog:getInputText() or recreated.reply_draft
            local moved_cursor = reopened and recreated._reply_dialog._input_widget.charpos
            local keyboard = reopened and recreated._reply_dialog:isKeyboardVisible()
            record("draft-rotation-reopened", reopened)
            record("draft-rotation-text", actual or "<missing>")
            record("draft-rotation-cursor", moved_cursor or "<missing>")
            record("draft-rotation-keyboard", not not keyboard)
            shot("rotated-draft")
            assert(reopened and actual == draft and moved_cursor == cursor and keyboard,
                "STANDALONE_HISTORY_DRAFT_LOST_ON_ROTATION: expected open reply with " .. draft
                    .. ", observed " .. tostring(reopened) .. " / " .. tostring(actual))
            reply = recreated._reply_dialog
            tap(assert(reply.button_table:getButtonById("attached_passage")))
            local overlay = assert(reply._assistant_overlay)
            assert(not reply:isKeyboardVisible() and UIManager:isWidgetShown(overlay))
            recreated = rotate(recreated, rotation)
            reply = assert(recreated._reply_dialog, "Reply vanished while its passage was open")
            local new_overlay = assert(reply._assistant_overlay, "Passage vanished after rotating the reply")
            assert(new_overlay ~= overlay and top() == new_overlay and not UIManager:isWidgetShown(overlay))
            assert(not reply:isKeyboardVisible() and reply:getInputText() == draft
                and reply._input_widget.charpos == cursor)
            tap(assert(new_overlay.button_table:getButtonById("close")))
            assert(UIManager:isWidgetShown(reply) and not reply._assistant_overlay and reply:isKeyboardVisible())
            record("draft-rotation-overlay", "restored")
            print("STANDALONE_HISTORY_DRAFT_ROTATION_OK")
            return
        end
        choose(reply, "Cancel")
        record("draft-reopened", draft)
        local notebook = assert(Notebook.getPath(first_book))
        assert(not Notebook.exists(first_book))
        viewer:getNotebookAction().callback()
        record("notebook-status", dismiss("Saved to notebook"))
        assert(Notebook.getPath(first_book) == notebook and read(notebook):find("End of the local answer.", 1, true))
        write(output .. "/standalone-notebook.md", read(notebook))
        Browser:closeAllDialogs()

        selectSession(reader, first_book)
        choose(exportMenu(), "Copy to Clipboard")
        record("clipboard-status", dismiss("Chat copied to clipboard"))
        local clipboard = assert(Device.input.getClipboardText())
        assert(clipboard:find(book_title, 1, true) and clipboard:find(question, 1, true))
        write(output .. "/standalone-history-clipboard.md", clipboard)

        local picker, confirmation = pickFolder(reader)
        if rotation_case == "picker" then
            UIManager:broadcastEvent(Event:new("SetRotationMode", (rotation + 1) % 4))
            local reopened
            await(function()
                for widget in UIManager:topdown_widgets_iter() do
                    if getmetatable(widget) == PathChooser and widget ~= picker then
                        reopened = widget
                        return true
                    end
                end
            end, "Export folder picker did not recreate after rotation")
            local size = screen:getSize()
            local new_confirmation = reopened.button_dialog
            local same_path = reopened.path == export_dir
            local new_confirmation_visible = new_confirmation and UIManager:isWidgetShown(new_confirmation) or false
            local old_confirmation_visible = UIManager:isWidgetShown(confirmation)
            record("picker-rotation-size", ("%dx%d"):format(size.w, size.h))
            record("picker-rotation-same-path", same_path)
            record("picker-rotation-reopened-confirmation", new_confirmation_visible)
            record("picker-rotation-old-confirmation-visible", old_confirmation_visible)
            shot("rotated-picker")
            assert(same_path and new_confirmation_visible and not old_confirmation_visible,
                "STANDALONE_HISTORY_PICKER_CONFIRMATION_LOST_ON_ROTATION: expected one current confirmation, observed "
                    .. tostring(new_confirmation_visible) .. " new / " .. tostring(old_confirmation_visible) .. " old")
            choose(new_confirmation, "Cancel")
            assert(not reopened._assistant_path_window and top() == reopened)
            record("picker-rotation-direct-close", "cleared")
            reopened:onMenuHold({ path = export_dir })
            UIManager:forceRePaint()
            choose(assert(reopened.button_dialog), "Choose")
            assert(not UIManager:isWidgetShown(reopened) and not reopened._assistant_path_window)
            record("picker-rotation-save-status", dismiss("Saved to:"))
            assert(read(retry_path) == clipboard and read(previous_path) == "Existing standalone export\n")
            record("picker-rotation-files", listFiles(export_dir))
            print("STANDALONE_HISTORY_PICKER_ROTATION_OK")
            return
        end
        local rename, attempts, complete_staging = os.rename, 0, false
        os.rename = function(path, target)
            if path == retry_path .. ".koassistant-tmp" and target == retry_path then
                attempts = attempts + 1
                complete_staging = read(path) == clipboard
                return nil, "fixture export publish failure"
            end
            return rename(path, target)
        end
        local ok, err = pcall(choose, confirmation, "Choose")
        os.rename = rename
        assert(ok, err)
        assert(attempts == 1 and complete_staging and listFiles(export_dir) == filename)
        assert(read(previous_path) == "Existing standalone export\n")
        record("failed-write-attempts", attempts)
        record("failed-write-staged-content", complete_staging)
        record("failed-write-status", dismiss("Failed to save"))
        record("failed-write-files", listFiles(export_dir))
        assert(history:getChatById(first_book, id), "Failed export changed stored chat")
        Browser:closeAllDialogs()
        reader = switchBook(reader, second_book)
        assert(history:getChatById(second_book, other_id).title == "Other history"
            and not history:getChatById(second_book, id))
        record("switched-book", "Other Book")
        local _, retry_confirmation = pickFolder(reader)
        choose(retry_confirmation, "Choose")
        record("retry-status", dismiss("Saved to:"))
        assert(read(retry_path) == clipboard and read(previous_path) == "Existing standalone export\n")
        record("retry-files", listFiles(export_dir))

        selectSession(reader, first_book)
        choose(Browser.current_options_dialog, "Delete Chat")
        local confirm = assert(top())
        assert(getmetatable(confirm) == ConfirmBox and confirm.ok_text == "Delete")
        tap(findButton({ buttontable = confirm.movable[1][1][3] }, "Delete"))
        record("delete-status", dismiss("Chat deleted"))
        Browser:closeAllDialogs()
        reader = switchBook(reader, first_book)
        assert(not history:getChatById(first_book, id) and not history:getChatIndex()[first_book])
        assert(history:getChatById(second_book, other_id).title == "Other history"
            and read(retry_path) == clipboard and read(notebook):find("End of the local answer.", 1, true))
        record("deleted-session-reload", "missing")
        record("other-session-reload", history:getChatById(second_book, other_id).title)
        assertStockProfile()
        print("STANDALONE_HISTORY_EXPORT_OK")
    end)
    resume()
end
