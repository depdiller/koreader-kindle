return function(session)
    local UIManager = session.UIManager
    local tapText = session.tapText
    local confirm = session.confirm
    local savedChat = session.savedChat
    local reader = session.reader
    local Browser = session.Browser
    local translate = session.translate
    local open_book = session.open_book
    local history = session.history
    local closeHistory = session.closeHistory
    local showHistory = session.showHistory
    local openMenuAction = session.openMenuAction
    local saved = session.saved
    local withWriteFailure = session.withWriteFailure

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
end
