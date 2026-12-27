return function(session)
    local Device = session.Device
    local UIManager = session.UIManager
    local confirm = session.confirm
    local savedChat = session.savedChat
    local reader = session.reader
    local output = session.output
    local Browser = session.Browser
    local translate = session.translate
    local open_book = session.open_book
    local second_book = session.second_book
    local history = session.history
    local showHistory = session.showHistory
    local openMenuAction = session.openMenuAction
    local saved = session.saved
    local withWriteFailure = session.withWriteFailure
    local partialNotice = session.partialNotice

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
end
