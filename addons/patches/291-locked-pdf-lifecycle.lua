local Font = require("ui/font")
local Size = require("ui/size")
local Layout = require("kindle_action_layout")
local TextWidget = require("ui/widget/textwidget")
local InputDialog = require("ui/widget/inputdialog")
local PdfDocument = require("document/pdfdocument")
local ReaderUI = require("apps/reader/readerui")
local Screen = require("device").screen
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template

local doShowReader = ReaderUI.doShowReader
local unlockDocumentWithPassword = ReaderUI.unlockDocumentWithPassword

function ReaderUI:doShowReader(file, ...)
    if self._cancel_locked_pdf then self._cancel_locked_pdf() end
    -- Direct desktop and Android open calls need the same wait as showReader.
    if not coroutine.running() and type(file) == "string" and file:lower():match("%.pdf$") then
        local pending = coroutine.create(doShowReader)
        local ok, err = coroutine.resume(pending, self, file, ...)
        if not ok then error(debug.traceback(pending, err), 0) end
        return
    end
    return doShowReader(self, file, ...)
end

local function filenamePreview(filename, width)
    local stem, extension = filename:match("^(.*)(%.[Pp][Dd][Ff])$")
    local face = Font:getFace("x_smallinfofont")
    local suffix = TextWidget:new{ text = extension, face = face }
    local prefix = TextWidget:new{
        text = stem,
        face = face,
        max_width = width - 2 * Size.padding.large - suffix:getWidth(),
    }
    local fitted, clipped = prefix:getFittedText()
    prefix:free()
    suffix:free()
    return clipped ~= nil and fitted .. "…" .. extension or filename
end

function ReaderUI:unlockDocumentWithPassword(document, ...)
    if not document.file:lower():match("%.pdf$") then
        unlockDocumentWithPassword(self, document, ...)
        local button = self.password_dialog.buttons[1][1]
        if button.id ~= "close" then return end
        local cancel = button.callback
        local cancelled = false
        button.callback = function()
            if cancelled then return end
            cancelled = true
            document:close()
            return cancel()
        end
        return
    end

    local filename = select(2, util.splitFilePathName(document.file))
    local width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.8)
    local preview = filenamePreview(filename, width)
    local pending = coroutine.running() or self._coroutine
    local dialog, details, cancel
    local finished = false
    local function finish(success, closing)
        if finished then return end
        finished = true
        if self._cancel_locked_pdf == cancel then self._cancel_locked_pdf = nil end
        if self.password_dialog == dialog then self.password_dialog = nil end
        if self._coroutine == pending then self._coroutine = nil end
        if details then
            local child = details
            details = nil
            UIManager:close(child)
        end
        if not success then document:close() end
        if not closing then UIManager:close(dialog) end
        if pending and coroutine.status(pending) == "suspended" then
            local ok, err = coroutine.resume(pending, success)
            if not ok then logger.err(debug.traceback(pending, err)) end
        end
    end
    cancel = function() finish(false) end

    local function showFilename()
        if finished or details then return end
        local keyboard_visible = dialog:isKeyboardVisible()
        if keyboard_visible then dialog:onCloseKeyboard() end
        details = TextViewer:new{
            title = _("Full file name"),
            text = filename,
        }
        details.onCloseWidget = function(child)
            if details == child then
                details = nil
                if keyboard_visible and UIManager:isWidgetShown(dialog) then
                    dialog:onShowKeyboard()
                end
            end
            return TextViewer.onCloseWidget(child)
        end
        UIManager:show(details)
    end
    local actions = {
        { text = _("Cancel"), id = "close", font_bold = false, callback = cancel },
        {
            text = _("Unlock"),
            id = "unlock_pdf",
            is_enter_default = true,
            font_bold = true,
            callback = function()
                if finished then return end
                if self:onVerifyPassword(document) then
                    finish(true)
                else
                    dialog:setInputText("")
                    dialog.title = T(_("%1 · Incorrect password"), _("Unlock PDF"))
                    dialog.title_bar:setTitle(dialog.title)
                end
            end,
        },
    }
    local rows = { actions }
    local row_width = width - 2 * InputDialog.button_padding
    if preview ~= filename then
        local filename_button = { text = _("Full file name…"), id = "pdf_filename",
            font_bold = false, callback = showFilename }
        table.insert(actions, 2, filename_button)
        if not Layout.fit(actions, row_width) then
            table.remove(actions, 2)
            Layout.fit({ filename_button }, row_width)
            rows[2] = { filename_button }
        end
    end
    Layout.fit(actions, row_width)
    dialog = InputDialog:new{
        title = _("Unlock PDF"),
        width = width,
        condensed = true,
        description = preview,
        text_type = "password",
        buttons = rows,
    }
    dialog.onCloseWidget = function(widget)
        finish(false, true)
        return InputDialog.onCloseWidget(widget)
    end
    self._cancel_locked_pdf = cancel
    self.password_dialog = dialog
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local getCoverPageImage = PdfDocument.getCoverPageImage

function PdfDocument:getCoverPageImage(...)
    if self.is_locked then return end
    return getCoverPageImage(self, ...)
end
