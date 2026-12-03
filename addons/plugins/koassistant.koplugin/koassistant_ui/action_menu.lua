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
    if trigger and layout and layout.attach then
        layout.attach(menu, trigger, options)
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

function ActionMenu.keepInputState(menu, reopen)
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
        return function(owner) reopen(owner, draft) end
    end
end

return ActionMenu
