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

require("koassistant_ui.export_chooser")(ActionMenu)

return ActionMenu
