local UIManager = require("ui/uimanager")

local ActionMenu = {}

function ActionMenu.close(owner)
    local submenu = owner._assistant_submenu
    local ownership = package.loaded.kindle_dialog_ownership
    if ownership then
        ownership.close(submenu)
    elseif submenu then
        UIManager:close(submenu)
    end
end

function ActionMenu.show(owner, menu, trigger, options)
    local layout = package.loaded.kindle_action_layout
    if trigger and layout and options and options.titlebar then
        layout.attachTitleMenu(menu, options.titlebar, owner, nil, options)
    elseif trigger and layout and layout.attach then
        layout.attach(menu, trigger, options, owner)
    elseif trigger then
        menu.movable.anchor = function() return trigger, options and options.prefer_down end
        menu.movable.ges_events = {}
        menu.movable.key_events = {}
    end
    local ownership = package.loaded.kindle_dialog_ownership
    if ownership then
        ownership.show(owner, menu, "_assistant_submenu")
        return
    end
    ActionMenu.close(owner)
    owner._assistant_submenu = menu
    local on_close = menu.onCloseWidget
    menu.onCloseWidget = function(closing)
        if owner._assistant_submenu == closing then owner._assistant_submenu = nil end
        ActionMenu.close(closing)
        if on_close then on_close(closing) end
    end
    UIManager:show(menu)
end

function ActionMenu.showTitleMenu(owner, menu, controller, slot)
    if controller then
        local close = menu.onCloseWidget
        function menu:onCloseWidget()
            if controller[slot] == self then controller[slot] = nil end
            return close(self)
        end
    end
    local titlebar = owner.title_bar
    ActionMenu.show(owner, menu, titlebar.left_button.image.dimen, {
        titlebar = titlebar,
        prefer_down = true,
    })
end

-- ButtonDialog scrolls its buttons, while its heading always takes up space.
function ActionMenu.titledDialog(options, details)
    local ButtonDialog = require("ui/widget/buttondialog")
    local Screen = require("device").screen
    local Size = require("ui/size")
    local TextWidget = require("ui/widget/textwidget")
    options.width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
    local width = options.width - 2 * (Size.border.window + Size.padding.button
        + ButtonDialog.info_padding + ButtonDialog.info_margin) - Size.padding.small
    local function fit(text)
        local label = TextWidget:new{
            text = text:gsub("%s+", " "),
            face = ButtonDialog.info_face,
            max_width = width,
        }
        local fitted, ellipsis = label:getFittedText()
        label:free(true)
        return ellipsis and fitted .. "…" or fitted
    end
    local lines = { fit(options.title) }
    for _, detail in ipairs(details or {}) do
        lines[#lines + 1] = fit(detail)
    end
    options.title = table.concat(lines, "\n")
    return ButtonDialog:new(options)
end

function ActionMenu.captureReopen(menu)
    if not menu then return end
    if menu._assistant_capture_reopen then return menu:_assistant_capture_reopen() end
    return menu._assistant_reopen
end

function ActionMenu.trackInputConfirmation(dialog)
    local ownership = package.loaded.kindle_dialog_ownership
    if not ownership then return end
    local row = dialog.buttons[1]
    local button = row[#row]
    if button.id ~= "close" then return end
    local close = button.callback
    button.callback = function()
        local previous = UIManager:getTopmostVisibleWidget()
        close()
        local confirmation = UIManager:getTopmostVisibleWidget()
        if confirmation ~= previous and getmetatable(confirmation) == require("ui/widget/multiconfirmbox") then
            ownership.track(dialog, confirmation, "_assistant_leave_confirmation")
        end
    end
end

function ActionMenu.keepInputState(menu, reopen, capture)
    function menu:_assistant_capture_reopen()
        local input = self._input_widget
        input:resyncPos()
        local draft = {
            text = self:getInputText(),
            cursor = input.charpos,
            top_line = input.top_line_num,
            keyboard = self:isKeyboardVisible(),
            edited = self:isTextEdited() or self._text_modified,
            confirming_close = self._assistant_leave_confirmation ~= nil,
        }
        if capture then capture(draft) end
        return function(owner) reopen(owner, draft) end
    end
end

function ActionMenu.showTextPrompt(owner, spec, draft, parent)
    local InputDialog = require("ui/widget/inputdialog")
    draft = draft or { text = spec.text or "", keyboard = true }
    local dialog
    dialog = InputDialog:new{
        title = spec.title,
        input = draft.text,
        input_hint = spec.hint,
        keyboard_visible = draft.keyboard,
        _charpos = draft.cursor,
        buttons = { {
            {
                text = spec.cancel_text,
                id = "close",
                callback = function() UIManager:close(dialog) end,
            },
            {
                text = spec.confirm_text,
                id = "ok",
                is_enter_default = spec.confirm_on_enter,
                callback = function()
                    local text = dialog:getInputText()
                    if spec.validate and not spec.validate(text) then return end
                    UIManager:close(dialog)
                    spec.confirm(owner, text)
                end,
            },
        } },
    }
    ActionMenu.keepInputState(dialog, spec.reopen or function(new_owner, state)
        ActionMenu.showTextPrompt(new_owner, spec, state)
    end)
    if owner then
        owner:showOwnedMenu(dialog, nil, nil, parent)
    elseif parent then
        ActionMenu.show(parent, dialog)
    else
        UIManager:show(dialog)
    end
    if draft.keyboard then dialog:onShowKeyboard() end
    return dialog
end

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

return ActionMenu
