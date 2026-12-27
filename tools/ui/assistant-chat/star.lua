return function(session, viewer, nextCase)
    local tapButton = session.tapButton
    local reader = session.reader
    local document = session.document
    local history = session.history
    local buttonByText = session.buttonByText
    local titleEditor = session.titleEditor
    local pinStar = session.pinStar
    local removeNotice = session.removeNotice
    local rotate = session.rotate

    G_reader_settings:saveSetting("chat_storage_version", 2)
    local before = #history:getChatsUnified(reader, document)
    pinStar(viewer, "star")
    local cancelling = titleEditor("Save Chat")
    removeNotice(cancelling)
    tapButton(cancelling.button_table:getButtonById("close"))
    assert(not viewer.original_history.chat_id and #history:getChatsUnified(reader, document) == before,
        "Cancel Star saved an unconfirmed chat")
    pinStar(viewer, "star")
    local editor = titleEditor("Save Chat")
    editor:setInputText("Star after rotation", true)
    rotate(function(rotated)
        tapButton(buttonByText(titleEditor("Save Chat"), "Save"))
        local id = assert(rotated.original_history.chat_id)
        assert(history:getChatById(document, id).starred,
            "Saving from Star did not star the new conversation")
        reader:saveSettings()
        assert(history:getChatById(document, id).starred, "Reader settings flush lost the Star")
        removeNotice(rotated)
        assert(pinStar(rotated, "star"):find("Unstar Conversation", 1, true))
        reader:saveSettings()
        assert(not history:getChatById(document, id).starred, "Unstar did not survive the Reader settings flush")
        removeNotice(rotated)
        local doc_settings = reader.doc_settings
        local restore_flush = rawget(doc_settings, "flush")
        doc_settings.flush = function() return nil end
        local ok, err = pcall(pinStar, rotated, "star")
        doc_settings.flush = restore_flush
        assert(ok, err)
        reader:saveSettings()
        assert(not history:getChatById(document, id).starred,
            "A failed Star write updated the live settings and persisted on the next flush")
        nextCase()
    end)
end
