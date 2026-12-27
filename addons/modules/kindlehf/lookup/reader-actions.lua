local Device = require("device")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local logger = require("logger")
local _ = require("gettext")

local Actions = {}

-- ReaderUI is not necessarily loaded when the patches are installed.
function Actions.reader()
    return require("apps/reader/readerui").instance
end

function Actions.capture(notes, word, reader, selection, parent)
    local ok, entry = pcall(notes.capture, word, nil, reader, selection)
    if ok then return { entry = entry, parent = parent } end
    local origin = parent and "Translate" or "Dictionary"
    logger.warn(origin .. ": failed to capture Vocabulary source", entry)
end

function Actions.editNote(highlight, index, selection, text, save)
    if index then
        highlight:editNote(index, false, text)
    elseif selection then
        index = (save or highlight.saveBookNote)(highlight, selection, true)
        if index then highlight:editNote(index, true, text) end
    end
end

function Actions.copy(text)
    Device.input.setClipboardText(text)
    UIManager:show(Notification:new{ text = _("Copied to clipboard.") })
end

return Actions
