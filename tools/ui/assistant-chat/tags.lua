return function(session, viewer, nextCase)
    local UIManager = session.UIManager
    local tapButton = session.tapButton
    local reader = session.reader
    local document = session.document
    local history = session.history
    local step = session.step
    local buttonByText = session.buttonByText
    local findWindow = session.findWindow
    local titleEditor = session.titleEditor
    local tapMore = session.tapMore
    local removeNotice = session.removeNotice
    local rotate = session.rotate

    G_reader_settings:saveSetting("chat_storage_version", 2)
    tapMore(viewer, "tag_chat")
    local saving = titleEditor("Save Chat")
    saving:setInputText("Chat to tag", true)
    tapButton(buttonByText(saving, "Save"))
    local id = assert(viewer.original_history.chat_id)
    removeNotice(viewer)
    local tags = UIManager:getTopmostVisibleWidget()
    tapButton(buttonByText(tags, "+ Add new tag"))
    local editor = titleEditor("New Tag")
    editor:setInputText("Draft tag", true)
    rotate(function(rotated)
        local recreated = titleEditor("New Tag")
        assert(recreated ~= editor and recreated:getInputText() == "Draft tag", "Rotation lost the tag draft")
        recreated:setInputText("#Edited tag", true)
        tapButton(buttonByText(recreated, "Add"))
        local chat = assert(history:getChatById(document, id))
        assert(chat.tags[1] == "Edited tag" and not UIManager:isWidgetShown(recreated),
            "Adding a tag after rotation used the stale editor")
        reader:saveSettings()
        assert(history:getChatById(document, id).tags[1] == "Edited tag",
            "Reader settings flush lost the new Tag")
        removeNotice(rotated)
        local refreshed = UIManager:getTopmostVisibleWidget()
        tapButton(buttonByText(refreshed, "#Edited tag ✕"))
        UIManager:close(rotated)
        UIManager:scheduleIn(0.35, function()
            step(function()
                reader:saveSettings()
                assert(#history:getChatById(document, id).tags == 0
                    and not findWindow(function(widget) return widget.title == "Manage Tags" end),
                    "Removing a tag reopened the menu after Chat closed")
                nextCase()
            end)
        end)
    end)
end
