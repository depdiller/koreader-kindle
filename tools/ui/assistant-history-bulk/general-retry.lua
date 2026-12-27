return function(session)
    local UIManager = session.UIManager
    local confirm = session.confirm
    local savedChat = session.savedChat
    local reader = session.reader
    local Browser = session.Browser
    local translate = session.translate
    local open_book = session.open_book
    local history = session.history
    local showHistory = session.showHistory
    local openMenuAction = session.openMenuAction
    local saved = session.saved
    local partialNotice = session.partialNotice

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
end
