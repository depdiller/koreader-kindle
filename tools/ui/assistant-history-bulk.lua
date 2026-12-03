local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local DocSettings = require("docsettings")
local DataStorage = require("datastorage")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local LuaSettings = require("luasettings")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local time = require("ui/time")

local function tap(button)
    local box = assert(button.dimen)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "tap",
        pos = Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) },
        time = time.now(),
    }))
    UIManager:forceRePaint()
end

local function tapText(buttons, label)
    for _, row in ipairs(buttons.buttons_layout) do
        for _, button in ipairs(row) do
            if button.text == label then
                tap(button)
                return
            end
        end
    end
    error("Missing button: " .. label)
end

local function confirm(label)
    local dialog = UIManager:getTopmostVisibleWidget()
    assert(getmetatable(dialog) == ConfirmBox, "Delete did not show a confirmation")
    tapText(dialog.movable[1][1][3], label)
end

local function savedChat(path, id)
    return {
        id = id,
        document_path = path,
        title = id,
        timestamp = os.time(),
        messages = { { role = "assistant", content = "A stored answer" } },
    }
end

return function(reader, output, finish)
    local History = require("koassistant_chat_history_manager")
    local Browser = require("koassistant_chat_history_dialog")
    local translate = require("koassistant_gettext")
    local root = output .. "/chat-bulk"
    local open_book = reader.document.file
    local second_book = root .. "/Second book.txt"
    local settings = reader.doc_settings
    local original_chats = settings:readSetting("koassistant_chats")
    local original_version = G_reader_settings:readSetting("chat_storage_version")
    local original_index = G_reader_settings:readSetting("koassistant_chat_index")
    local last_opened = LuaSettings:open(DataStorage:getSettingsDir() .. "/koassistant_last_opened.lua")
    local original_recent = last_opened:readSetting("last_opened")
    local original_index_validated = Browser._session_chat_index_validated
    local originals = {}
    local errors = {}
    local history
    for widget in UIManager:topdown_widgets_iter() do originals[widget] = true end

    local function closeHistory()
        Browser:closeAllDialogs()
        local closing = {}
        for widget in UIManager:topdown_widgets_iter() do
            if not originals[widget] then closing[#closing + 1] = widget end
        end
        for _, widget in ipairs(closing) do
            if UIManager:isWidgetShown(widget) then UIManager:close(widget) end
        end
    end

    local function showHistory(document_path)
        Browser:showChatHistoryBrowser(reader, document_path, history, { features = {} })
        UIManager:forceRePaint()
        return assert(Browser.current_menu)
    end

    local function openMenuAction(menu, label)
        tap(menu.title_bar.left_button)
        local options = assert(Browser.current_options_dialog)
        tapText(options.buttontable, translate(label))
        return UIManager:getTopmostVisibleWidget()
    end

    local function saved(id, path)
        return history:getChatById(path or open_book, id)
    end

    local function withWriteFailure(book_path, action)
        local flush = DocSettings.flush
        local write_attempts = 0
        DocSettings.flush = function(self, data, ...)
            if self.data.doc_path == book_path then
                write_attempts = write_attempts + 1
                return nil
            end
            return flush(self, data, ...)
        end
        local ok, err = xpcall(action, debug.traceback)
        DocSettings.flush = flush
        assert(ok, err)
        assert(write_attempts == 1, "The fixture did not intercept one write to the selected book")
    end

    local function partialNotice()
        local notice = UIManager:getTopmostVisibleWidget()
        assert(notice.text and notice.text:find(translate("Some chats could not be deleted. Try again."), 1, true)
            and notice.icon == "notice-warning", "Partial Delete all did not explain that chats remain")
        return notice
    end

    local cases = {
        function()
            assert(history:saveChatToDocSettings(reader, savedChat(open_book, "Cancel and delete A")))
            assert(history:saveChatToDocSettings(reader, savedChat(open_book, "Cancel and delete B")))
            local menu = showHistory(open_book)
            openMenuAction(menu, "Delete all chats for this book")
            confirm(require("gettext")("Cancel"))
            assert(Browser.current_menu == menu and UIManager:isWidgetShown(menu)
                and saved("Cancel and delete A") and saved("Cancel and delete B"),
                "Cancelling Delete all changed the book history")

            local closing = openMenuAction(menu, "Delete all chats for this book")
            Browser:closeAllDialogs()
            assert(not UIManager:isWidgetShown(closing) and saved("Cancel and delete A"),
                "Closing History left the bulk confirmation open or applied it")
            menu = showHistory(open_book)
            openMenuAction(menu, "Delete all chats for this book")
            confirm(translate("Delete"))
            assert(not saved("Cancel and delete A") and not saved("Cancel and delete B"),
                "Book Delete all left the records on disk")
            assert(not history:getChatIndex()[open_book], "Book Delete all left the book in the search index")
            reader:saveSettings()
            assert(not saved("Cancel and delete A") and not saved("Cancel and delete B"),
                "Reader settings flush restored the deleted book history")
        end,
        function()
            assert(history:saveChatToDocSettings(reader, savedChat(open_book, "Cannot remove yet")))
            local menu = showHistory(open_book)
            withWriteFailure(open_book, function()
                openMenuAction(menu, "Delete all chats for this book")
                confirm(translate("Delete"))
            end)
            assert(Browser.current_menu == menu and UIManager:isWidgetShown(menu)
                and history:getChatIndex()[open_book] and saved("Cannot remove yet"),
                "Book Delete all left the book list or lost its index after a failed write")
            closeHistory()
            local documents = showHistory()
            local first = assert(documents.item_table[1])
            documents:onMenuHold(first)
            UIManager:forceRePaint()
            tapText(UIManager:getTopmostVisibleWidget().buttontable, translate("Delete All Chats"))
            confirm(translate("Delete"))
            reader:saveSettings()
            assert(not history:getChatIndex()[open_book] and not saved("Cannot remove yet"),
                "Delete all from the held book row did not commit on retry")
        end,
        function()
            assert(history:saveChatToDocSettings(reader, savedChat(open_book, "Retry only")))
            assert(history:saveChatToDocSettings(nil, savedChat(second_book, "Remove other book")))
            assert(history:saveGeneralChat(savedChat("__GENERAL_CHATS__", "Remove general chat")))
            assert(history:saveMultiBookChat(savedChat("__MULTI_BOOK_CHATS__", "Remove book comparison")))
            local all = showHistory()
            withWriteFailure(open_book, function()
                openMenuAction(all, "Delete all chats")
                confirm(translate("Delete"))
            end)
            assert(saved("Retry only") and history:getChatIndex()[open_book],
                "Global Delete all dropped the failed book from the History index")
            assert(not saved("Remove other book", second_book) and not history:getChatIndex()[second_book]
                and #history:getGeneralChats() == 0 and #history:getMultiBookChats() == 0,
                "Global Delete all did not finish the writable locations")
            local notice = partialNotice()
            Device.screen:shot(output .. "/chat-history-bulk-partial.png")
            UIManager:close(notice)
            reader:saveSettings()
            local remaining = assert(Browser.current_menu, "History closed instead of showing the failed book")
            assert(#remaining.item_table == 1)
            openMenuAction(remaining, "Delete all chats")
            confirm(translate("Delete"))
            reader:saveSettings()
            assert(not saved("Retry only") and not next(history:getChatIndex()) and not Browser.current_menu,
                "Retry did not clear the remaining chats and their index")
        end,
        function()
            assert(history:saveGeneralChat(savedChat("__GENERAL_CHATS__", "General chat to retry")))
            assert(history:saveChatToDocSettings(reader, savedChat(open_book, "Another book chat to remove")))
            local all = showHistory()
            local open = io.open
            io.open = function(path, mode)
                if path == history.GENERAL_CHAT_FILE .. ".koassistant-tmp" and mode == "wb" then
                    return nil, "Simulated write failure"
                end
                return open(path, mode)
            end
            local ok, err = xpcall(function()
                openMenuAction(all, "Delete all chats")
                confirm(translate("Delete"))
            end, debug.traceback)
            io.open = open
            assert(ok, err)
            assert(history:getGeneralChatById("General chat to retry") and not saved("Another book chat to remove"),
                "A failed General write prevented deleting another book or erased the General chat")
            UIManager:close(partialNotice())
            openMenuAction(assert(Browser.current_menu), "Delete all chats")
            confirm(translate("Delete"))
            assert(not history:getGeneralChatById("General chat to retry") and not Browser.current_menu,
                "Retry did not clear the remaining General chat")
        end,
        function()
            assert(history:saveChatToDocSettings(reader, savedChat(open_book, "Retry from Settings")))
            assert(history:saveGeneralChat(savedChat("__GENERAL_CHATS__", "Delete from Settings")))
            local schema = require("koassistant_settings_schema")
            local settings_manager = require("koassistant_ui.settings_manager")
            local function itemById(items, id)
                for _, item in ipairs(items) do
                    if item.id == id then return item end
                end
                error("Missing Settings item: " .. id)
            end
            local backup = itemById(schema.items, "backup_and_reset")
            local reset = itemById(backup.items, "reset_settings")
            local item = itemById(reset.items, "clear_chat_history")
            local action = settings_manager:createMenuItem(reader.koassistant, item, schema)
            local general_path, multi_path = History.GENERAL_CHAT_FILE, History.MULTI_BOOK_CHAT_FILE
            History.GENERAL_CHAT_FILE, History.MULTI_BOOK_CHAT_FILE = history.GENERAL_CHAT_FILE, history.MULTI_BOOK_CHAT_FILE
            local ok, err = xpcall(function()
                withWriteFailure(open_book, function()
                    action.callback()
                    UIManager:forceRePaint()
                    confirm(require("gettext")("OK"))
                end)
                UIManager:close(partialNotice())
                assert(saved("Retry from Settings") and history:getChatIndex()[open_book]
                    and not history:getGeneralChatById("Delete from Settings"),
                    "Settings Clear all did not preserve the failed book and clear the writable chats")
                reader:saveSettings()
                action.callback()
                UIManager:forceRePaint()
                confirm(require("gettext")("OK"))
                local notice = UIManager:getTopmostVisibleWidget()
                assert(notice.text == translate("One chat deleted."), "Settings retry did not confirm success")
                reader:saveSettings()
                assert(not saved("Retry from Settings") and not history:getChatIndex()[open_book],
                    "Reader settings flush restored chats deleted on the Settings retry")
            end, debug.traceback)
            History.GENERAL_CHAT_FILE, History.MULTI_BOOK_CHAT_FILE = general_path, multi_path
            assert(ok, err)
        end,
        function()
            G_reader_settings:saveSetting("chat_storage_version", 1)
            history:ensureChatDirectory()
            local messages = {
                getMessages = function() return savedChat(open_book, "Legacy chat").messages end,
                getModel = function() return "fixture" end,
            }
            assert(history:saveChat(open_book, "Legacy first", messages, { id = "legacy-first" }))
            assert(history:saveChat(open_book, "Legacy first", messages, { id = "legacy-first" }))
            assert(history:saveChat(open_book, "Legacy second", messages, { id = "legacy-second" }))
            local backup = history:getDocumentChatDir(open_book) .. "/legacy-first.lua.old"
            assert(lfs.attributes(backup, "mode") == "file")
            local all = showHistory()
            local remove = os.remove
            os.remove = function(path)
                if path == backup then return nil, "Simulated backup removal failure" end
                return remove(path)
            end
            local ok, err = xpcall(function()
                openMenuAction(all, "Delete all chats")
                confirm(translate("Delete"))
            end, debug.traceback)
            os.remove = remove
            assert(ok, err)
            assert(saved("legacy-first") and not saved("legacy-second") and Browser.current_menu,
                "Legacy Delete all lost its failed chat or skipped writable chat files")
            UIManager:close(UIManager:getTopmostVisibleWidget())
            openMenuAction(assert(Browser.current_menu), "Delete all chats")
            confirm(translate("Delete"))
            assert(not saved("legacy-first") and not lfs.attributes(backup, "mode"),
                "Legacy retry did not remove the remaining chat and its backup")
        end,
    }

    local ok, err = xpcall(function()
        assert(lfs.mkdir(root))
        local book = assert(io.open(second_book, "w"))
        book:write("Second book for the isolated History scenario")
        book:close()
        G_reader_settings:saveSetting("chat_storage_version", 2)
        G_reader_settings:saveSetting("koassistant_chat_index", {})
        settings:saveSetting("koassistant_chats", {})
        assert(settings:flush())
        history = History:new()
        history.CHAT_DIR = root .. "/legacy"
        history.GENERAL_CHAT_FILE = root .. "/general.lua"
        history.MULTI_BOOK_CHAT_FILE = root .. "/multi.lua"
        for _, run in ipairs(cases) do
            local passed, failure = xpcall(run, debug.traceback)
            if not passed then errors[#errors + 1] = failure end
            closeHistory()
            settings:saveSetting("koassistant_chats", {})
            assert(settings:flush())
            G_reader_settings:saveSetting("koassistant_chat_index", {})
        end
    end, debug.traceback)
    if not ok then errors[#errors + 1] = err end
    closeHistory()
    settings:saveSetting("koassistant_chats", original_chats)
    G_reader_settings:saveSetting("chat_storage_version", original_version)
    G_reader_settings:saveSetting("koassistant_chat_index", original_index)
    last_opened:saveSetting("last_opened", original_recent):flush()
    Browser._session_chat_index_validated = original_index_validated
    reader:saveSettings()
    finish(#errors == 0, table.concat(errors, "\n"))
end
