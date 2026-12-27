local UIManager, record, later = ...

local function press(dialog, label)
    UIManager:forceRePaint()
    assert(UIManager:isWidgetShown(dialog), "Expected visible dialog for " .. label)
    for _, row in ipairs(dialog.buttons) do
        for _, button in ipairs(row) do
            if button.text == label then
                assert(button.enabled ~= false)
                button.callback()
                return
            end
        end
    end
    error("Expected KOAssistant action " .. label)
end

local function checkChatAction(instance, file, action)
    local plugin = assert(instance.koassistant)
    local prototype = getmetatable(plugin).__index
    local original = prototype.showKOAssistantDialogForFile
    local receiver, received_file
    function prototype:showKOAssistantDialogForFile(target)
        receiver, received_file = self, target
    end
    local ok, err = xpcall(action, debug.traceback)
    prototype.showKOAssistantDialogForFile = original
    assert(ok, err)
    return receiver, received_file == file
end

local function checkHistory(reader, name)
    local file = reader.document.file
    local dispatched_here, file_matches = checkChatAction(reader, file, function()
        reader.history:onShowHist()
        local menu = assert(reader.history.booklist_menu)
        menu:onMenuHold({ file = file, text = "test-book.txt" })
        press(assert(menu.file_dialog), "Chat/Action (KOA)")
        if UIManager:isWidgetShown(menu.file_dialog) then UIManager:close(menu.file_dialog) end
        menu.close_callback()
    end)
    record("history", name, dispatched_here == reader.koassistant, file_matches)
end

local function checkManager(manager, file, retired, continuation)
    local plugin = assert(manager.koassistant)
    local function route(receiver)
        if receiver == plugin then return "active-manager" end
        if receiver and receiver == retired.plugin then return "closed-direct-reader" end
        return "unexpected"
    end
    local receiver, file_matches = checkChatAction(manager, file, function()
        manager.file_chooser:onFileHold({ path = file, is_file = true })
        local dialog = assert(manager.file_chooser.file_dialog)
        press(dialog, "Chat/Action (KOA)")
        if UIManager:isWidgetShown(dialog) then UIManager:close(dialog) end
    end)
    record("file-dialog", route(receiver), file_matches)

    local prototype = getmetatable(plugin).__index
    local original = prototype.compareSelectedBooks
    local expected = { [file] = true, [file .. ".other.txt"] = true }
    function prototype:compareSelectedBooks(files)
        prototype.compareSelectedBooks = original
        local count = 0
        for _ in pairs(files) do count = count + 1 end
        record("multi-select", route(self), count, files[file] == true and files[file .. ".other.txt"] == true)
        -- Let the real callback return before opening and closing another book.
        later(0, continuation)
    end
    local ok, err = xpcall(function()
        manager.selected_files = expected
        manager:onShowPlusMenu()
        press(assert(manager.plus_dialog), "Compare with KOAssistant")
        manager.selected_files = nil
    end, debug.traceback)
    if not ok then
        prototype.compareSelectedBooks = original
        error(err)
    end
end

return checkHistory, checkManager
