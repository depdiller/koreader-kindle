return function(session)
    local UIManager = session.UIManager
    local confirm = session.confirm
    local savedChat = session.savedChat
    local reader = session.reader
    local History = session.History
    local translate = session.translate
    local open_book = session.open_book
    local history = session.history
    local saved = session.saved
    local withWriteFailure = session.withWriteFailure
    local partialNotice = session.partialNotice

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
end
