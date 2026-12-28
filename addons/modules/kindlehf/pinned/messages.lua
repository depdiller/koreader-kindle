local InputDialog = require("ui/widget/inputdialog")
local InputContainer = require("ui/widget/container/inputcontainer")
local ButtonTable = require("ui/widget/buttontable")
local UIManager = require("ui/uimanager")
local Windows = require("kindle_dialog_ownership")
local Screen = require("device").screen
local _ = require("gettext")
local load = ...
local Symbols = load("symbols")
local Messages = {}

function Messages.empty(reader)
    return InputContainer:new{
        onClose = function(self)
            UIManager:close(self)
            return true
        end,
        key_events = { Close = { { require("device").input.group.Back } } },
        ui = reader,
    }
end

function Messages.missing(view)
    local result = view.results and view.results[view.dict_index]
    return result and result.no_result and not result.lookup_cancelled
end

function Messages.edit(session)
    local view = session.view
    local reader = session.reader
    local dict = session.channel == "dict"
    local dialog
    local function submit()
        local query = dialog:getInputText():match("^%s*(.-)%s*$")
        if query == "" or not Windows.isActive(dialog) then return end
        Windows.close(dialog)
        if session.view ~= view then return end
        -- An edited query has no right to the old book range.
        local selection = session.text == query and session.selection or nil
        package.loaded.kindle_pin.lookup(reader, session.channel, query, selection)
    end
    dialog = InputDialog:new{
        title = dict and _("Dictionary lookup") or _("Translate a word"),
        input = session.text or "",
        buttons = { {
            { text = _("Cancel"), callback = function() Windows.close(dialog) end },
            { text = dict and _("Look up") or _("Translate"), is_enter_default = true, callback = submit },
        } },
    }
    Windows.show(view, dialog, "_pin_edit")
    dialog:onShowKeyboard()
end

function Messages.dock(session)
    if session.folded then return end
    local row = {}
    local view = session.view
    local function add(label, callback)
        row[#row + 1] = {
            text = label, font_size = 18, font_bold = false,
            callback = function()
                if session.view == view and Windows.isActive(view) then callback() end
            end,
        }
    end
    local label = _("Edit lookup")
    if session.empty then
        label = session.channel == "dict" and _("Look up a word") or _("Translate a word")
    end
    add(label, function() Messages.edit(session) end)
    local settings = package.loaded.kindle_button_layouts.get()
    if not session.empty and session.channel == "dict" and settings.channels == "both" then
        add(_("Translate"), function()
            local selection = session.selection
            if selection ~= session.reader.highlight.selected_text then selection = nil end
            package.loaded.kindle_pin.lookup(session.reader, "trans", session.text, selection)
        end)
    end
    return ButtonTable:new{ width = Screen:getWidth(), buttons = { row }, show_parent = view }
end

function Messages.paint(session, bb, area)
    local label = _("No definition found.")
    if session.empty then
        label = session.channel == "dict" and _("Hold a word to look it up.") or _("Hold a word to translate it.")
    end
    Symbols.text(bb, area, label, 19, 0, false, true)
end

return Messages
