return function(session, viewer, nextCase)
    local UIManager = session.UIManager
    local tapButton = session.tapButton
    local reader = session.reader
    local HistoryDialog = session.HistoryDialog
    local document = session.document
    local history = session.history
    local buttonByText = session.buttonByText
    local titleEditor = session.titleEditor
    local tapMore = session.tapMore
    local removeNotice = session.removeNotice
    local save = session.save
    local rotate = session.rotate

    local id = save(viewer, "Chat to reopen")
    UIManager:close(viewer)
    local chat = assert(history:getChatById(document, id))
    HistoryDialog:continueChat(reader, document, chat, history, { features = {} })
    local saved_viewer = assert(HistoryDialog.current_chat_viewer)
    UIManager:forceRePaint()
    tapMore(saved_viewer, "tag_chat")
    tapButton(buttonByText(UIManager:getTopmostVisibleWidget(), "+ Add new tag"))
    local editor = titleEditor("New Tag")
    editor:setInputText("Saved legacy tag", true)
    rotate(function(rotated)
        local recreated = titleEditor("New Tag")
        assert(rotated ~= saved_viewer and recreated ~= editor
            and recreated:getInputText() == "Saved legacy tag",
            "History Chat did not restore its tag editor with the draft")
        tapButton(buttonByText(recreated, "Add"))
        assert(history:getChatById(document, id).tags[1] == "Saved legacy tag",
            "Tag did not persist for the legacy History Chat")
        removeNotice(rotated)
        tapButton(buttonByText(UIManager:getTopmostVisibleWidget(), "Done"))
        assert(UIManager:getTopmostVisibleWidget() == rotated, "Closing Tags did not return to History Chat")
        nextCase()
    end, function() return HistoryDialog.current_chat_viewer end)
end
