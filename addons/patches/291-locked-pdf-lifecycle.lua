local Font = require("ui/font")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local InputDialog = require("ui/widget/inputdialog")
local PdfDocument = require("document/pdfdocument")
local ReaderUI = require("apps/reader/readerui")
local Screen = require("device").screen
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template

local unlockDocumentWithPassword = ReaderUI.unlockDocumentWithPassword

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
    local dialog
    local finished = false
    local function finish(success)
        if finished then return end
        finished = true
        self:closeDialog()
        if not success then document:close() end
        coroutine.resume(self._coroutine, success)
    end
    local function showFilename()
        local keyboard_visible = dialog:isKeyboardVisible()
        if keyboard_visible then dialog:onCloseKeyboard() end
        UIManager:show(TextViewer:new{
            title = _("Full file name"),
            text = filename,
            close_callback = function()
                if keyboard_visible then dialog:onShowKeyboard() end
            end,
        })
    end
    dialog = InputDialog:new{
        title = _("Unlock PDF"),
        width = width,
        description = preview,
        text_type = "password",
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function() finish() end,
                },
                {
                    text = _("Unlock"),
                    is_enter_default = true,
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
            },
            preview ~= filename and { { text = _("Read full file name"), callback = showFilename } } or nil,
        },
    }
    self.password_dialog = dialog
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local getCoverPageImage = PdfDocument.getCoverPageImage

function PdfDocument:getCoverPageImage(...)
    if self.is_locked then return end
    return getCoverPageImage(self, ...)
end
