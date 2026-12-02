local PdfDocument = require("document/pdfdocument")
local ReaderUI = require("apps/reader/readerui")
local unlockDocumentWithPassword = ReaderUI.unlockDocumentWithPassword

function ReaderUI:unlockDocumentWithPassword(document, ...)
    unlockDocumentWithPassword(self, document, ...)

    -- ButtonTable reads the configured callback on every activation and after a dialog rebuild.
    local cancel_button = self.password_dialog.buttons[1][1]
    if cancel_button.id ~= "close" then
        return
    end

    local cancel = cancel_button.callback
    local cancelled
    cancel_button.callback = function()
        if cancelled then return end
        cancelled = true
        document:close()
        return cancel()
    end
end

local getCoverPageImage = PdfDocument.getCoverPageImage

function PdfDocument:getCoverPageImage(...)
    if self.is_locked then return end
    return getCoverPageImage(self, ...)
end
