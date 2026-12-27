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
end
