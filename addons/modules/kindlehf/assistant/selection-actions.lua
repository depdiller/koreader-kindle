-- Reader and plugin entry points for the selected answer fragment.
-- Resolve optional plugin dependencies only when that action is selected.
local Notification = require("ui/widget/notification")
local Event = require("ui/event")
local Device = require("device")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")

local Actions = {}

function Actions.bookHighlight(opts)
    local ui = opts.ui
    if ui and ui == require("apps/reader/readerui").instance
            and ui.document and ui.document.file == opts.document_path
            and opts.selection and opts.selection.pos0 and opts.selection.pos1 then
        return ui.highlight
    end
end

function Actions.createNote(opts, text)
    local highlight = Actions.bookHighlight(opts)
    if not highlight or not highlight.saveBookNote then return end
    local ok, index = pcall(highlight.saveBookNote, highlight, opts.selection, true)
    if ok and index then
        highlight:editNote(index, true, text, opts.owner)
    else
        if not ok then logger.warn("KOA popup: failed to create note highlight", index) end
        UIManager:show(Notification:new{ text = _("Failed to create highlight") })
    end
end

function Actions.copy(text)
    Device.input.setClipboardText(text)
    UIManager:show(Notification:new{ text = _("Copied to clipboard.") })
end

function Actions.lookup(opts, text)
    local context = opts.owner and opts.vocabulary_entry
        and { entry = opts.vocabulary_entry, parent = opts.owner }
    opts.ui:handleEvent(Event:new("LookupWord", text, nil, nil, nil, nil, nil, context))
end

function Actions.translate(opts, text)
    local action = require("prompts/actions").getById("translate")
    local config = require("koassistant_request").translation(opts.configuration)
    require("koassistant_dialogs").executeDirectAction(
        opts.ui, action, text, config, opts.plugin, nil, opts.vocabulary_entry, opts.owner)
end

function Actions.canAppend(path)
    return path and path ~= "__GENERAL_CHATS__" and path ~= "__MULTI_BOOK_CHATS__"
        and require("koassistant_notebook").getPath(path)
end

return Actions
