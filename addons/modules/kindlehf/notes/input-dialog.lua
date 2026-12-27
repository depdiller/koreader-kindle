local logger = require("logger")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Size = require("ui/size")
local Device = require("device")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local Screen = Device.screen
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")
local bookPassage = require("kindle_book_passage")

local NoteInputDialog = InputDialog:extend{}

function NoteInputDialog:onCloseWidget()
    bookPassage.close(self)
    bookPassage.closeConfirmation(self)
    InputDialog.onCloseWidget(self)
    local discard = self.discard_draft
    if discard then discard() end
    self.discard_draft = nil
end

function NoteInputDialog:init()
    self.screen_margin = Screen:scaleBySize(15)
    local width = math.floor(Screen:getWidth() * 0.9)
    if self.width ~= width then
        self.width = width
        self.text_width = nil
    end
    self._note_target = Layout.target()

    local previous, real_getHeight = rawget(Screen, "getHeight"), Screen.getHeight
    rawset(Screen, "getHeight", function(s) return real_getHeight(s) - 2 * self.screen_margin end)
    local ok, err = pcall(InputDialog.init, self)
    rawset(Screen, "getHeight", previous)
    if not ok then error(err, 0) end

    local real_h = real_getHeight(Screen)
    self.screen_height = real_h
    local kb_h = self.keyboard_visible and self._input_widget:getKeyboardDimen().h or 0
    self[1].dimen.h = real_h - kb_h
    if self.ges_events and self.ges_events.Tap then
        self.ges_events.Tap[1].range.h = real_h
    end
end

function NoteInputDialog:_addScrollButtons(nav_bar)
    InputDialog._addScrollButtons(self, nav_bar)
    local row = self.buttons[1]
    local row_width = self.width - 2 * self.button_padding
    local height = self._note_target - 2 * Size.padding.buttontable
    local source_row = self.buttons[2]
    -- Reserve square scroll buttons, then measure the text actions with the remaining width.
    local actions, arrows = {}, {}
    for _, button in ipairs(row) do
        button.height = height
        button.font_bold = button.is_enter_default == true
        button.width = nil
        local group = (button.id == "up" or button.id == "down") and arrows or actions
        group[#group + 1] = button
    end
    for _, button in ipairs(arrows) do
        Layout.compactTrigger(button)
        button.width = self._note_target
    end
    if source_row then actions[#actions + 1] = source_row[1] end
    if Layout.fit(actions, row_width - #arrows * (self._note_target + Size.line.medium)) then
        for _, button in ipairs(arrows) do actions[#actions + 1] = button end
        row = actions
        self.buttons[1] = row
        self.buttons[2] = nil
    end
    Layout.styleToolbar(row)
    if #arrows > 0 and #row > #arrows then
        row[#row - #arrows].no_vertical_sep = false
    end
end

-- Only this editor's keyboard is part of the same cancel repaint. Keep the
-- native close event (input method, focus and visibility) and fullscreen policy.
local function cancelEditor(dialog)
    local keyboard = dialog._input_widget and dialog._input_widget.keyboard
    if dialog.fullscreen or not keyboard or not keyboard._refresh or not UIManager:isWidgetShown(keyboard) then
        return UIManager:close(dialog, "ui")
    end
    local previous, refresh = rawget(keyboard, "_refresh"), keyboard._refresh
    keyboard._refresh = function(kb, _, fullscreen) return refresh(kb, false, fullscreen) end
    local ok, err = pcall(UIManager.close, UIManager, dialog, "ui")
    keyboard._refresh = previous
    if not ok then error(err, 0) end
end

local function showFailure(document, err)
    logger.warn("Unable to save book note", err)
    local message = document and document._kindlehf_pdf_write_blocked
        and _("PDF changes could not be restored. Copy your draft before reopening the book.")
        or _("Could not save this note. Your draft is still open.")
    UIManager:show(InfoMessage:new{ text = message })
end

local function editorPorts(context, save)
    return {
        save = save,
        cancel = function() cancelEditor(context.dialog) end,
        close = function() UIManager:close(context.dialog) end,
        isOpen = function() return UIManager:isWidgetShown(context.dialog) end,
        setDiscard = function(fn) context.dialog.discard_draft = fn end,
        discard = context.discard,
        removeFromDetails = context.removeFromDetails,
        warn = function(err) showFailure(context.ui.document, err) end,
        confirm = function(marker, confirmed)
            bookPassage.confirm(context.dialog, {
                text = marker and _("Remove this note?") or _("Remove the note text and keep the highlight?"),
                ok_text = _("Remove"),
                ok_callback = confirmed,
            })
        end,
    }
end

local function configure(opts, context, Editor)
    local annotation = context.annotation
    local previous = annotation.note
    local row = opts.buttons[1]
    local ports = editorPorts(context, row[3].callback)
    row[1].callback = ports.cancel
    row[3].text = _("Save note")
    row[3].callback = function()
        return Editor.submit(ports, annotation, previous, context.is_new, context.dialog:getInputText())
    end
    if annotation.text and annotation.text ~= "" then
        opts.buttons[2] = { {
            text = _("Book passage…"),
            id = "book_passage",
            font_bold = false,
            height = Layout.buttonHeight(),
            callback = function() bookPassage.show(annotation.text, context.dialog) end,
        } }
    end
end

return function(new, opts, context, Editor)
    if context.annotation then configure(opts, context, Editor) end
    local dialog = new(NoteInputDialog, opts)
    context.dialog = dialog
    dialog.discard_draft = context.discard
    Windows.track(context.owner, dialog)
    return dialog
end
