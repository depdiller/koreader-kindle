local ReaderHighlight = require("apps/reader/modules/readerhighlight")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local DataStorage = require("datastorage")
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")

local selection = DataStorage:getDataDir() .. "/patches/kindlehf/selection/"
local Actions = dofile(selection .. "actions.lua")
local Lifecycle = dofile(selection .. "lifecycle.lua")
local Session = dofile(selection .. "session.lua")
local Commands = dofile(selection .. "commands.lua")
local Annotations = dofile(selection .. "annotations.lua")
local Book = dofile(selection .. "book.lua")
local Geometry = dofile(selection .. "geometry.lua")
local Placement = dofile(selection .. "placement.lua")
local Dialogs = dofile(selection .. "dialogs.lua")
local openActions = dofile(selection .. "submenu.lua")(Dialogs, Placement)
local installSelectionRefresh = dofile(selection .. "refresh.lua")

local session = Session.new(Lifecycle, Windows, function(dialog)
    return UIManager:isWidgetShown(dialog)
end)
local present = dofile(selection .. "toolbar.lua")(Dialogs, Placement, openActions, function(reader, index, labels)
    return Commands.collect(reader, index, Actions, labels, session)
end)

local orig_init = ReaderHighlight.init
local orig_clear = ReaderHighlight.clear
local orig_onHold = ReaderHighlight.onHold
local orig_onHoldRelease = ReaderHighlight.onHoldRelease
local orig_onTap = ReaderHighlight.onTap
local orig_onClose = ReaderHighlight.onClose
local orig_onHighlightSearch = ReaderHighlight.onHighlightSearch

-- Migrate the old center default once. Later explicit position changes use the native setting.
if not G_reader_settings:isTrue("kindle_highlight_position_migrated") then
    if G_reader_settings:readSetting("highlight_dialog_position", "center") == "center" then
        G_reader_settings:saveSetting("highlight_dialog_position", "gesture")
    end
    G_reader_settings:saveSetting("kindle_highlight_position_migrated", true)
end

function ReaderHighlight:onClose(keep_highlight)
    if session:closeForAction(self) then return end
    return orig_onClose(self, keep_highlight)
end

function ReaderHighlight:onHighlightSearch()
    if session:closeForAction(self) then return end
    return orig_onHighlightSearch(self)
end

function ReaderHighlight:clear(clear_id)
    local decision = Lifecycle.clear(self.highlight_dialog, self.clear_id, clear_id)
    if decision == "consume" then self.clear_id = nil end
    if decision ~= "clear" then return end
    self.hold_screen_pos = nil
    self.released_hold_pos = nil
    self.selected_link = nil
    self.selected_text = nil
    return orig_clear(self, clear_id)
end

function ReaderHighlight:onHold(arg, ges)
    local handled = orig_onHold(self, arg, ges)
    if handled and self.selected_text then self.hold_screen_pos = ges.pos:copy() end
    return handled
end

function ReaderHighlight:onHoldRelease()
    if not self.clear_id then self.released_hold_pos = self.hold_pos end
    return orig_onHoldRelease(self)
end

function ReaderHighlight:onTap(arg, ges)
    if ges and Lifecycle.dismissOnTap(self.hold_pos, self.released_hold_pos, self.highlight_dialog,
            self.clear_id, self.select_mode, self._current_indicator_pos) then
        self:clear()
        return true
    end
    return orig_onTap(self, arg, ges)
end

function ReaderHighlight:init()
    orig_init(self)
    Commands.install(self._highlight_buttons)
end

installSelectionRefresh(ReaderHighlight, Layout.refresh)

function ReaderHighlight:onShowHighlightMenu(index)
    session:show(self, index, present)
end

function ReaderHighlight:lookupDict(index)
    if session:closeForAction(self) then return end
    Book.lookup(self, index, Geometry.boxes)
end

ReaderHighlight._getHighlightAnchor = Geometry.anchor
ReaderHighlight._getSubmenuAnchor = Geometry.submenuAnchor

function ReaderHighlight:saveHighlightFormatted(extend_to_sentence, hlStyle, hlColor)
    logger.dbg("save highlight")
    return Annotations.save(self, Book, extend_to_sentence, hlStyle, hlColor)
end

ReaderHighlight.saveBookNote = Annotations.saveBookNote
ReaderHighlight.addNote = Annotations.addNote
