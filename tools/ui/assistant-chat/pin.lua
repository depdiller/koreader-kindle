return function(session, viewer, nextCase)
    local UIManager = session.UIManager
    local tapButton = session.tapButton
    local Pins = session.Pins
    local document = session.document
    local answer = session.answer
    local buttonByText = session.buttonByText
    local titleEditor = session.titleEditor
    local pinStar = session.pinStar
    local removeNotice = session.removeNotice
    local rotate = session.rotate

    pinStar(viewer, "pin")
    local editor = titleEditor("Pin as Artifact")
    editor:setInputText("Draft pin", true)
    rotate(function(rotated)
        local recreated = titleEditor("Pin as Artifact")
        assert(recreated ~= editor and recreated:getInputText() == "Draft pin",
            "Pin editor was not restored with its draft on rotation")
        recreated:setInputText("Renamed pin", true)
        tapButton(buttonByText(recreated, "Pin"))
        local entries = Pins.getPinnedForDocument(document)
        assert(#entries == 1 and entries[1].name == "Renamed pin" and entries[1].result == answer,
            "Pin did not save the edited title and current answer")
        removeNotice(rotated)
        assert(pinStar(rotated, "pin") == "Unpin Artifact" and #Pins.getPinnedForDocument(document) == 0)
        removeNotice(rotated)
        pinStar(rotated, "pin")
        local closing = titleEditor("Pin as Artifact")
        UIManager:close(rotated)
        assert(not UIManager:isWidgetShown(closing), "Pin editor outlived its Chat")
        nextCase()
    end)
end
