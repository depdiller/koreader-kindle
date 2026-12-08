-- Run from the repository root with luajit tools/test-locked-pdf-release.lua.
-- Pass --baseline to run the same assertions without the add-on.
local core = "runtime/kindlehf-v2025.10/koreader/frontend/"
local ReaderUI, Document, InputDialog, UIManager, PdfDocument = {}, {}, {}, {}, {}
local function load_method(file, class, method, env)
    local stream = assert(io.open(core .. file))
    local source = stream:read("*a")
    stream:close()
    local first = assert(source:find("function " .. class .. ":" .. method .. "(", 1, true))
    local last = assert(source:find("\nend", first, true)) + 3
    setfenv(assert(loadstring(source:sub(first, last), method)), setmetatable(env, { __index = _G }))()
end

local function noop() end
local target = "locked.pdf"
local document, refs
local registry = {}
function registry:getReferenceCount(file)
    assert(file == target)
    return refs
end
function registry:closeDocument(file)
    refs = assert(self:getReferenceCount(file)) - 1
    return refs
end
package.loaded["document/documentregistry"] = registry
package.loaded["apps/reader/readerui"] = ReaderUI
package.loaded["ui/widget/inputdialog"] = InputDialog
package.loaded["ui/uimanager"] = UIManager
package.loaded["logger"] = { err = error }
package.loaded["ui/widget/textviewer"] = {}
local device = { screen = {
    getWidth = function() return 600 end,
    getHeight = function() return 800 end,
    getSize = function() return { w = 600, h = 800 } end,
} }
package.loaded["device"] = device
package.loaded["ui/widget/infomessage"] = { new = function(_, config) return config end }
package.loaded["gettext"] = function(text) return text end
package.loaded["ffi/util"] = { template = function(text, value) return (text:gsub("%%1", value)) end }
package.loaded["util"] = { splitFilePathName = function(file) return "", file end }
package.loaded["ui/size"] = { padding = { large = 12 } }
package.loaded["kindle_action_layout"] = { buttonHeight = function() return 61 end }
package.loaded["ui/font"] = { getFace = noop }
package.loaded["ui/widget/textwidget"] = {
    new = function(_, config)
        config.getWidth = function() return 20 end
        config.getFittedText = function(self) return self.text end
        config.free = noop
        return config
    end,
}
package.loaded["document/pdfdocument"] = PdfDocument
load_method("document/pdfdocument.lua", "PdfDocument", "getCoverPageImage", { PdfDocument = PdfDocument })
load_method("document/document.lua", "Document", "close",
    { Document = Document, logger = { dbg = noop } })
load_method("apps/reader/readerui.lua", "ReaderUI", "unlockDocumentWithPassword",
    { ReaderUI = ReaderUI, InputDialog = InputDialog, UIManager = UIManager,
      logger = { dbg = noop }, _ = function(text) return text end })
load_method("apps/reader/readerui.lua", "ReaderUI", "doShowReader",
    { ReaderUI = ReaderUI, DocumentRegistry = registry, UIManager = UIManager,
      Screen = device.screen, logger = { info = noop } })
load_method("apps/reader/readerui.lua", "ReaderUI", "closeDocument", { ReaderUI = ReaderUI })
load_method("apps/reader/readerui.lua", "ReaderUI", "onCloseWidget", { ReaderUI = ReaderUI, logger = { dbg = noop } })
load_method("ui/widget/inputdialog.lua", "InputDialog", "onCloseDialog", { InputDialog = InputDialog })
load_method("ui/widget/inputdialog.lua", "InputDialog", "_backupRestoreButtons", { InputDialog = InputDialog })

function InputDialog:new(dialog)
    setmetatable(dialog, { __index = self })
    dialog:_backupRestoreButtons()
    dialog.title_bar = { setTitle = function(_, title) dialog.visible_title = title end }
    local config = dialog.buttons[1][1]
    dialog.button_table = {
        getButtonById = function(_, id)
            assert(id == "close" and config.id == id)
            return { enabled = true, callback = function() config.callback() end }
        end,
    }
    return dialog
end
InputDialog.onShowKeyboard = noop
InputDialog.onCloseWidget = noop
function InputDialog:setInputText(text) self.password = text end
UIManager.show = noop
function UIManager:close(widget) return widget:onCloseWidget() end
ReaderUI.closeDialog = noop
function ReaderUI:onVerifyPassword(doc)
    assert(doc == document)
    return self.password_dialog.password == "valid"
end

if arg[1] ~= "--baseline" then
    dofile("addons/patches/291-locked-pdf-lifecycle.lua")
end

local native_closes
local function reset_document(references)
    refs = references
    native_closes = 0
    document = setmetatable({
        file = target,
        is_open = true,
        _document = { close = function() native_closes = native_closes + 1 end },
    }, { __index = Document })
end
local function new_document(other_refs)
    reset_document(1 + other_refs)
    local reader = setmetatable({}, { __index = ReaderUI })
    local outcome = {}
    reader._coroutine = coroutine.create(function()
        reader:unlockDocumentWithPassword(document)
        outcome.success = coroutine.yield()
        outcome.finished = true
    end)
    assert(coroutine.resume(reader._coroutine))
    return reader, outcome
end

local reader, outcome = new_document(1)
local cancelled_dialog = reader.password_dialog
assert(cancelled_dialog:onCloseDialog())
assert(outcome.finished and not outcome.success and refs == 1 and native_closes == 0,
    "Cancel must release exactly the pending open's reference")
assert(cancelled_dialog:onCloseDialog())
assert(refs == 1 and native_closes == 0, "Cancel was allowed to release the other reference")

reader, outcome = new_document(0)
local first_dialog = reader.password_dialog
first_dialog.buttons[1][2].callback()
assert(reader.password_dialog == first_dialog and refs == 1 and not outcome.finished)
assert(first_dialog.visible_title:find("Incorrect password", 1, true))
assert(first_dialog.password == "")
reader.password_dialog:_backupRestoreButtons()
assert(reader.password_dialog:onCloseDialog())
assert(outcome.finished and refs == 0 and native_closes == 1, "wrong password then Cancel leaked the document")

reader, outcome = new_document(0)
UIManager:close(reader.password_dialog)
assert(outcome.finished and not outcome.success and refs == 0 and native_closes == 1,
    "Closing the dialog directly must settle the request and release the document")

reader, outcome = new_document(0)
reader.password_dialog.password = "valid"
reader.password_dialog.buttons[1][2].callback()
assert(outcome.finished and outcome.success and refs == 1 and native_closes == 0,
    "Unlock must keep the document alive for the new reader")
document:close()
assert(refs == 0 and native_closes == 1)

function registry:openDocument(file)
    assert(file == target)
    refs = refs + 1
    return document
end

local function fail_reader_open(already_released)
    reset_document(already_released and 1 or 0)
    document.is_locked = true
    local reported_error, displayed_error, library_opened, ignore_input, input_delay
    package.loaded["logger"].err = function(message) reported_error = message end
    UIManager.show = function(_, widget)
        if widget.text then displayed_error = widget.text end
    end
    device.setIgnoreInput = function(_, ignore) ignore_input = ignore end
    device.input = { inhibitInputUntil = function(_, delay) input_delay = delay end }
    ReaderUI.showFileManager = function(_, file) library_opened = file end
    ReaderUI.new = function(_, config)
        if not already_released then error("reader initialization failed") end
        config.doc_props = { display_title = "Locked PDF" }
        ReaderUI.instance = setmetatable(config, { __index = ReaderUI })
        return ReaderUI.instance
    end
    device.screen.setWindowTitle = function()
        local opened_reader = ReaderUI.instance
        opened_reader:closeDocument()
        opened_reader:onCloseWidget()
        error("reader initialization failed")
    end
    local opener = setmetatable({}, { __index = ReaderUI })
    opener:doShowReader(target)
    local prompt = assert(opener.password_dialog)
    prompt.password = "valid"
    prompt.buttons[1][2].callback()
    assert(not opener.password_dialog and not ReaderUI.instance)
    assert(reported_error:find("reader initialization failed", 1, true))
    assert(displayed_error and library_opened == target and ignore_input == false and input_delay)
end

fail_reader_open(false)
if arg[1] == "--trace" then print("failed-open", "sole", refs, native_closes) end
assert(refs == 0 and native_closes == 1, "failed reader startup leaked the unlocked PDF")
fail_reader_open(true)
if arg[1] == "--trace" then print("failed-open", "shared", refs, native_closes) end
assert(refs == 1 and native_closes == 0, "failed reader startup released the other owner's reference")
document:close()
assert(refs == 0 and native_closes == 1)

local pdf = setmetatable({
    is_locked = true,
    koptinterface = {
        getCoverPageImage = function(_, self)
            assert(not self.is_locked, "attempted rendering a locked native cover")
            return "cover"
        end,
    },
}, { __index = PdfDocument })
assert(not pdf:getCoverPageImage())
pdf.is_locked = false
assert(pdf:getCoverPageImage() == "cover")
print("Locked PDF release and cover extraction verified")
