local Device = require("device")
local DocumentRegistry = require("document/documentregistry")
local Font = require("ui/font")
local InfoMessage = require("ui/widget/infomessage")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local InputDialog = require("ui/widget/inputdialog")
local Layout = require("kindle_action_layout")
local PdfDocument = require("document/pdfdocument")
local ReaderUI = require("apps/reader/readerui")
local Screen = Device.screen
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

local function showFilename(request)
    if request.finished or request.details then return end
    local dialog = request.dialog
    local keyboard = dialog:isKeyboardVisible()
    if keyboard then dialog:onCloseKeyboard() end
    local details = TextViewer:new{
        title = _("Full file name"),
        text = request.filename,
    }
    request.details = details
    details.onCloseWidget = function(child)
        if request.details == child then
            request.details = nil
            if keyboard and UIManager:isWidgetShown(dialog) then dialog:onShowKeyboard() end
        end
        return TextViewer.onCloseWidget(child)
    end
    UIManager:show(details)
end

local function passwordButtons(request, width, clipped)
    local height = Layout.buttonHeight()
    local cancel = {
        text = _("Cancel"), id = "close", height = height,
        font_bold = false, callback = request.cancel,
    }
    local unlock = {
        text = _("Unlock"), id = "unlock", height = height,
        is_enter_default = true, callback = request.unlock,
    }
    if not clipped then return { { cancel, unlock } } end
    local full_name = {
        text = _("Read full file name"), id = "full_name", height = height,
        font_bold = false, callback = function() showFilename(request) end,
    }
    local row = { full_name, cancel, unlock }
    if Screen:getWidth() > Screen:getHeight() and Layout.fit(row, width - 2 * Size.padding.default) then
        return { row }
    end
    return { { cancel, unlock }, { full_name } }
end

local function passwordDialog(request)
    local width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.8)
    local preview = filenamePreview(request.filename, width)
    local dialog = InputDialog:new{
        title = _("Unlock PDF"),
        width = width,
        description = preview,
        text_type = "password",
        buttons = passwordButtons(request, width, preview ~= request.filename),
    }
    dialog.onCloseWidget = function(widget)
        request.finish(false, true)
        return InputDialog.onCloseWidget(widget)
    end
    return dialog
end

local function resumeOpen(reader, document, pending, success)
    if not pending or coroutine.status(pending) ~= "suspended" then return end
    local references = success and DocumentRegistry:getReferenceCount(document.file)
    local ok, err = coroutine.resume(pending, success)
    if ok then return end
    logger.err(debug.traceback(pending, err))
    if not success or (ReaderUI.instance and ReaderUI.instance.document == document) then return end
    -- Reader startup may have already released the pending reference.
    if references and references == DocumentRegistry:getReferenceCount(document.file) then
        document:close()
    end
    Device:setIgnoreInput(false)
    Device.input:inhibitInputUntil(0.2)
    UIManager:show(InfoMessage:new{ text = _("No reader engine for this file or invalid file.") })
    reader:showFileManager(document.file)
end

local function detach(reader, request, pending)
    if reader._cancel_locked_pdf == request.cancel then reader._cancel_locked_pdf = nil end
    if reader.password_dialog == request.dialog then reader.password_dialog = nil end
    if reader._coroutine == pending then reader._coroutine = nil end
    local details = request.details
    if details then
        request.details = nil
        UIManager:close(details)
    end
end

-- A direct close, native Cancel and a superseding open share this one-shot request.
local function pendingUnlock(ports)
    local request = { filename = ports.filename }
    function request.finish(success, closing)
        if request.finished then return end
        request.finished = true
        ports.detach(request)
        if not success then ports.release() end
        if not closing then ports.close(request.dialog) end
        ports.resume(success)
    end
    function request.cancel() request.finish(false) end
    function request.unlock()
        if request.finished then return end
        if ports.verify() then return request.finish(true) end
        ports.reject(request.dialog)
    end
    return request
end

local function nativePassword(reader, document, ...)
    unlockDocumentWithPassword(reader, document, ...)
    local button = reader.password_dialog.buttons[1][1]
    if button.id ~= "close" then return end
    local cancel = button.callback
    local cancelled = false
    button.callback = function()
        if cancelled then return end
        cancelled = true
        document:close()
        return cancel()
    end
end

function ReaderUI:unlockDocumentWithPassword(document, ...)
    if not document.file:lower():match("%.pdf$") then
        return nativePassword(self, document, ...)
    end
    local pending = coroutine.running() or self._coroutine
    local request = pendingUnlock{
        filename = select(2, util.splitFilePathName(document.file)),
        detach = function(active) detach(self, active, pending) end,
        release = function() document:close() end,
        close = function(dialog) UIManager:close(dialog) end,
        resume = function(success) resumeOpen(self, document, pending, success) end,
        verify = function() return self:onVerifyPassword(document) end,
        reject = function(dialog)
            dialog:setInputText("")
            dialog.title = T(_("%1 · Incorrect password"), _("Unlock PDF"))
            dialog.title_bar:setTitle(dialog.title)
        end,
    }
    request.dialog = passwordDialog(request)
    self._cancel_locked_pdf = request.cancel
    self.password_dialog = request.dialog
    UIManager:show(request.dialog)
    request.dialog:onShowKeyboard()
end

local getCoverPageImage = PdfDocument.getCoverPageImage

function PdfDocument:getCoverPageImage(...)
    if self.is_locked then return end
    return getCoverPageImage(self, ...)
end
