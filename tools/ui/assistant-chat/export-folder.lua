return function(session, viewer, nextCase)
    local UIManager = session.UIManager
    local tapButton = session.tapButton
    local output = session.output
    local screen = session.screen
    local answer = session.answer
    local buttonByText = session.buttonByText
    local removeNotice = session.removeNotice
    local rotate = session.rotate
    local openExport = session.openExport

    local lfs = require("libs/libkoreader-lfs")
    local destination = output .. "/chat-export"
    assert(lfs.mkdir(destination))
    local function chooseFolder(owner)
        local chooser = openExport(owner, destination)
        chooser:onMenuHold({ path = chooser.path .. "/." })
        UIManager:forceRePaint()
        return chooser, assert(chooser.button_dialog)
    end
    local chooser, confirmation = chooseFolder(viewer)
    rotate(function(rotated)
        local reopened = assert(rotated._actions_menu, "Rotation did not reopen the Export chooser")
        assert(reopened ~= chooser and reopened.path == destination and not UIManager:isWidgetShown(chooser)
            and not UIManager:isWidgetShown(confirmation) and UIManager:isWidgetShown(reopened.button_dialog),
            "Export lost the destination or pending confirmation during rotation")
        screen:shot(output .. "/chat-export-rotated.png")
        tapButton(buttonByText(reopened.button_dialog, "Choose"))
        local saved = 0
        for file in lfs.dir(destination) do
            if file ~= "." and file ~= ".." then
                local contents = assert(require("util").readFromFile(destination .. "/" .. file))
                assert(contents:find(answer, 1, true) and not contents:find("Original passage", 1, true),
                    "Export did not honor Reply only")
                saved = saved + 1
            end
        end
        assert(saved == 1, "Export wrote the wrong number of files")
        removeNotice(rotated)
        local closing, closing_confirmation = chooseFolder(rotated)
        UIManager:close(rotated)
        assert(not UIManager:isWidgetShown(closing) and not UIManager:isWidgetShown(closing_confirmation),
            "Export chooser or its folder confirmation outlived Chat")
        nextCase()
    end)
end
