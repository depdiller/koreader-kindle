return function(session)
    local UIManager = session.UIManager
    local lfs = session.lfs
    local confirm = session.confirm
    local savedChat = session.savedChat
    local Browser = session.Browser
    local translate = session.translate
    local open_book = session.open_book
    local history = session.history
    local showHistory = session.showHistory
    local openMenuAction = session.openMenuAction
    local saved = session.saved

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
end
