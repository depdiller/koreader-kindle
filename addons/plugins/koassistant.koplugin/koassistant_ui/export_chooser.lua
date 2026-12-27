local UIManager = require("ui/uimanager")

return function(ActionMenu)
    local function closePathWindow(chooser)
        local child = chooser._assistant_path_window
        if child then UIManager:close(child) end
    end

    -- Use the project ownership API when available. A stock PathChooser still owns
    -- the one active export child so rotation can capture it before teardown.
    local function trackPathWindow(chooser, window)
        local ownership = package.loaded.kindle_dialog_ownership
        if ownership then
            ownership.track(chooser, window, "_assistant_path_window")
            return
        end
        if chooser._assistant_path_window == window then return end
        closePathWindow(chooser)
        chooser._assistant_path_window = window
        local on_close = window.onCloseWidget
        function window:onCloseWidget()
            if chooser._assistant_path_window == self then chooser._assistant_path_window = nil end
            if on_close then on_close(self) end
        end
    end

    local function showFolderShortcuts(chooser)
        local FileManagerShortcuts = require("apps/filemanager/filemanagershortcuts")
        local shortcuts = FileManagerShortcuts:new()
        shortcuts:onShowFolderShortcutsDialog(function(path) chooser:changeToPath(path) end)
        local menu = shortcuts.shortcuts_menu
        -- The Chat owner will recreate the picker and its current child together.
        menu._recreate_func = nil
        menu._assistant_reopen = showFolderShortcuts
        trackPathWindow(chooser, menu)
    end

    local function showNewFolder(chooser, draft)
        local FileManager = require("apps/filemanager/filemanager")
        local InputDialog = require("ui/widget/inputdialog")
        local top = UIManager:getTopmostVisibleWidget()
        -- Use the native editor with the current chooser as receiver for path changes.
        FileManager.createFolder({ file_chooser = chooser })
        local dialog
        for widget in UIManager:topdown_widgets_iter() do
            if widget == top then break end
            if getmetatable(widget) == InputDialog then
                dialog = widget
                break
            end
        end
        if not dialog then return end
        local enter_folder = dialog._added_widgets[1][1]
        if draft then
            dialog:setInputText(draft.text, draft.edited)
            if draft.cursor then dialog._input_widget:moveCursorToCharPos(draft.cursor) end
            if draft.enter_folder ~= enter_folder.checked then enter_folder:toggleCheck() end
            if not draft.keyboard then dialog:onCloseKeyboard() end
        end
        ActionMenu.keepInputState(dialog, showNewFolder, function(state)
            state.enter_folder = enter_folder.checked
        end)
        trackPathWindow(chooser, dialog)
    end

    local function showFolderActions(chooser)
        local ButtonDialog = require("ui/widget/buttondialog")
        local _ = require("gettext")
        local menu
        local function open(callback)
            UIManager:close(menu)
            callback(chooser)
        end
        menu = ButtonDialog:new{
            buttons = {
                { { text = _("Folder shortcuts"), callback = function() open(showFolderShortcuts) end } },
                { { text = _("New folder"), callback = function() open(showNewFolder) end } },
            },
        }
        menu._assistant_reopen = showFolderActions
        trackPathWindow(chooser, menu)
        UIManager:show(menu)
    end

    function ActionMenu.showPathChooser(owner, options)
        local PathChooser = require("ui/widget/pathchooser")
        local chooser = PathChooser:new{
            title = options.title,
            path = options.path,
            show_hidden = options.show_hidden,
            select_directory = true,
            select_file = false,
            show_files = false,
            onConfirm = options.onConfirm,
            showPlusMenu = showFolderActions,
            onMenuHold = function(self, item)
                local previous = self.button_dialog
                local handled = PathChooser.onMenuHold(self, item)
                local confirmation = self.button_dialog
                if confirmation and confirmation ~= previous then
                    local path = item.path
                    confirmation._assistant_reopen = function(new_chooser)
                        new_chooser:onMenuHold({ path = path })
                    end
                    trackPathWindow(self, confirmation)
                end
                return handled
            end,
        }
        if not package.loaded.kindle_dialog_ownership then
            local on_close = chooser.onCloseWidget
            function chooser:onCloseWidget()
                closePathWindow(self)
                if on_close then on_close(self) end
            end
        end
        function chooser:_assistant_capture_reopen()
            local state = {
                title = options.title,
                path = self.path,
                show_hidden = options.show_hidden,
                onConfirm = options.onConfirm,
            }
            local reopen_child = ActionMenu.captureReopen(self._assistant_path_window)
            return function(new_owner)
                local new_chooser = ActionMenu.showPathChooser(new_owner, state)
                if reopen_child then reopen_child(new_chooser) end
            end
        end
        if owner.showOwnedMenu then
            owner:showOwnedMenu(chooser)
        else
            ActionMenu.show(owner, chooser)
        end
        return chooser
    end
end
