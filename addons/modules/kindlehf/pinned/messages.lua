local InputDialog = require("ui/widget/inputdialog")
local ButtonTable = require("ui/widget/buttontable")
local Windows = require("kindle_dialog_ownership")
local Screen = require("device").screen
local _ = require("gettext")
local load = ...
local Layout = require("kindle_action_layout")
local Symbols = load("symbols")
local Messages = {}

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
    local row = {}
    local view = session.view
    local function add(label, callback)
        row[#row + 1] = {
            text = label, height = Layout.buttonHeight(), font_size = 18, font_bold = false,
            callback = function()
                if session.view == view and Windows.isActive(view) then callback() end
            end,
        }
    end
    add(_("Edit lookup"), function() Messages.edit(session) end)
    local settings = package.loaded.kindle_button_layouts.get()
    if session.channel == "dict" and settings.channels == "both" then
        add(_("Translate"), function()
            local selection = session.selection
            if selection ~= session.reader.highlight.selected_text then selection = nil end
            package.loaded.kindle_pin.lookup(session.reader, "trans", session.text, selection)
        end)
    end
    return ButtonTable:new{ width = Screen:getWidth(), buttons = { row }, show_parent = view }
end

function Messages.paint(bb, area, view)
    local result = view.results[view.dict_index]
    local disabled = _("There are no enabled dictionaries.\nPlease check the 'Dictionary settings' menu.")
    local text = result.definition == disabled and _("No dictionaries enabled.") or _("No definition found.")
    Symbols.text(bb, area, text, 19, 0, false, true)
end

return Messages
