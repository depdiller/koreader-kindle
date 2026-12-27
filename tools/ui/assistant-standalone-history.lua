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

local assets = os.getenv("KINDLE_UI_DIR") or debug.getinfo(1, "S").source:match("^@(.+)/") or "."
local dir = assets .. "/assistant-standalone-history/"
local write, read, listFiles = assert(loadfile(dir .. "files.lua"))(lfs)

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

    local function resume(...)
        local ok, err = coroutine.resume(worker, ...)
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

    local session = {
        ConfirmBox = ConfirmBox,
        Device = Device,
        Event = Event,
        PathChooser = PathChooser,
        UIManager = UIManager,
        top = top,
        findButton = findButton,
        write = write,
        read = read,
        listFiles = listFiles,
        output = output,
        assertStockProfile = assertStockProfile,
        tap = tap,
        book_title = book_title,
        author = author,
        retry_path = retry_path,
        Browser = Browser,
        Notebook = Notebook,
        screen = screen,
        rotation = rotation,
        first_book = first_book,
        second_book = second_book,
        title = title,
        question = question,
        paragraph = paragraph,
        answer = answer,
        draft = draft,
        timestamp = timestamp,
        id = id,
        other_id = other_id,
        history = history,
        export_dir = export_dir,
        filename = filename,
        previous_path = previous_path,
        record = record,
        shot = shot,
        await = await,
        letViewerScroll = letViewerScroll,
        choose = choose,
        dismiss = dismiss,
        switchBook = switchBook,
        selectSession = selectSession,
        exportMenu = exportMenu,
        pickFolder = pickFolder,
    }

    local restore = assert(loadfile(dir .. "restore.lua"))(session)
    local rotateDraft = assert(loadfile(dir .. "draft-rotation.lua"))(session)
    local saveCopies = assert(loadfile(dir .. "notebook-and-clipboard.lua"))(session)
    local rotatePicker = assert(loadfile(dir .. "picker-rotation.lua"))(session)
    local retryExport = assert(loadfile(dir .. "export-retry.lua"))(session)

    worker = coroutine.create(function(active_reader)
        local viewer, reply = restore(active_reader)
        if rotation_case == "draft" then
            return rotateDraft(viewer, reply)
        end
        local notebook, clipboard = saveCopies(active_reader, viewer, reply)
        local picker, confirmation = pickFolder(active_reader)
        if rotation_case == "picker" then
            return rotatePicker(picker, confirmation, clipboard)
        end
        return retryExport(active_reader, confirmation, clipboard, notebook)
    end)
    resume(reader)
end
