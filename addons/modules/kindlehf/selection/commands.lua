local Device = require("device")
local util = require("util")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local _ = require("gettext")
local C_ = _.pgettext

local function highlight(reader)
    return {
        id = "save_book_highlight",
        text = _("Highlight"),
        enabled = reader.hold_pos ~= nil,
        callback = function()
            reader:saveHighlightFormatted(true)
            reader:onClose()
        end,
    }
end

local function translate(reader, index)
    return {
        text = _("Translate"),
        callback = function() reader:translate(index) end,
    }
end

local function note(reader)
    return {
        text = _("Add note…"),
        enabled = reader.hold_pos ~= nil,
        callback = function()
            reader:addNote()
            reader:onClose()
        end,
    }
end

local function dictionary(reader, index)
    return {
        id = "lookup_book_selection",
        text = _("Dictionary"),
        callback = function() reader:lookupDict(index) end,
    }
end

local function search(reader)
    return {
        text = _("Find in book"),
        callback = function() reader:onHighlightSearch() end,
    }
end

local function copy(reader)
    return {
        text = C_("Text", "Copy"),
        font_size = 18,
        font_bold = false,
        enabled = Device:hasClipboard(),
        callback = function()
            Device.input.setClipboardText(util.cleanupSelectedText(reader.selected_text.text))
            UIManager:show(Notification:new{ text = _("Selection copied to clipboard.") })
        end,
    }
end

local Commands = {}

-- Change only the stock entries, leaving plugin factories on this reader.
function Commands.install(factories)
    factories["03_copy"] = nil
    factories["04_add_note"] = nil
    factories["05_wikipedia"] = nil
    factories["06_dictionary"] = nil
    factories["07_translate"] = nil
    factories["12_search"] = nil

    factories["02_highlight"] = highlight
    factories["03_translate"] = translate
    factories["04_note"] = note
    factories["05_dict"] = dictionary
    factories["06_search"] = search
    factories["80_copy"] = copy
end

function Commands.collect(reader, index, actions, labels, session)
    local factories = reader._highlight_buttons
    local ids = actions.candidates(factories, index)
    local function visible(id)
        local button = factories[id](reader, index)
        if button and (not button.show_in_highlight_dialog_func or button.show_in_highlight_dialog_func()) then
            return button
        end
    end
    local icons, tools, ai = actions.group(ids, visible, labels)
    for _, action in ipairs(ai) do
        local callback = action.callback
        action.callback = function() session:runAI(reader, callback) end
    end
    return icons, tools, ai
end

return Commands
