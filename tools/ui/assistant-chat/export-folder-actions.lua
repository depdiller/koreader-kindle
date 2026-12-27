return function(session, viewer, nextCase)
    local UIManager = session.UIManager
    local tapButton = session.tapButton
    local output = session.output
    local screen = session.screen
    local buttonByText = session.buttonByText
    local titleEditor = session.titleEditor
    local rotate = session.rotate
    local openExport = session.openExport

    local lfs = require("libs/libkoreader-lfs")
    local destination = output .. "/chat-export-folders"
    assert(lfs.mkdir(destination))
    local function openFolderAction(chooser, label)
        chooser:onLeftButtonHold()
        UIManager:forceRePaint()
        tapButton(buttonByText(UIManager:getTopmostVisibleWidget(), label))
    end
    local chooser = openExport(viewer, destination)
    openFolderAction(chooser, "Folder shortcuts")
    local shortcuts = UIManager:getTopmostVisibleWidget()
    assert(shortcuts.title == "Folder shortcuts")
    rotate(function(rotated)
        local reopened = assert(rotated._actions_menu)
        local reopened_shortcuts = UIManager:getTopmostVisibleWidget()
        assert(reopened.path == destination and reopened_shortcuts ~= shortcuts
            and reopened_shortcuts.title == "Folder shortcuts" and not UIManager:isWidgetShown(shortcuts),
            "Rotation did not recreate Folder shortcuts with its Export chooser")
        UIManager:close(reopened_shortcuts)
        openFolderAction(reopened, "New folder")
        local editor = titleEditor("New folder")
        editor:setInputText("Fixture folder", true)
        editor._input_widget:moveCursorToCharPos(8)
        editor._added_widgets[1][1]:toggleCheck()
        rotate(function(with_folder)
            local current = titleEditor("New folder")
            assert(current ~= editor and current:getInputText() == "Fixture folder"
                and current._input_widget.charpos == 8 and current._added_widgets[1][1].checked
                and not UIManager:isWidgetShown(editor),
                "Rotation lost the new folder name, cursor, or enter-folder choice")
            screen:shot(output .. "/chat-export-folder-rotated.png")
            tapButton(buttonByText(current, "Create"))
            local target = destination .. "/Fixture folder"
            local current_chooser = assert(with_folder._actions_menu)
            assert(lfs.attributes(target, "mode") == "directory" and current_chooser.path == target,
                "Creating a folder did not update the current Export chooser")
            openFolderAction(current_chooser, "New folder")
            local closing = titleEditor("New folder")
            closing:setInputText("Unconfirmed folder", true)
            UIManager:close(with_folder)
            assert(not UIManager:isWidgetShown(closing) and not UIManager:isWidgetShown(current_chooser)
                and not lfs.attributes(target .. "/Unconfirmed folder", "mode"),
                "Closing Chat left a native folder editor open or wrote its draft")
            nextCase()
        end)
    end)
end
