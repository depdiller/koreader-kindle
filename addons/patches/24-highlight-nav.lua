local logger = require("logger")
logger.info("Applying highlight navigation patch")

local ReaderUI = require("apps/reader/readerui")
local ReaderHighlight = require("apps/reader/modules/readerhighlight")
local DataStorage = require("datastorage")
local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local _ = require("gettext")
local InfoMessage = require("ui/widget/infomessage")
local Windows = require("kindle_dialog_ownership")

local modules = DataStorage:getDataDir() .. "/patches/kindlehf/"
package.loaded.kindle_book_passage = dofile(modules .. "ui/book-note.lua")
local Annotations = dofile(modules .. "notes/annotations.lua")
local newNavigation = dofile(modules .. "notes/navigation.lua")
local showNote = dofile(modules .. "notes/viewer.lua")
local installPdf = dofile(modules .. "pdf/highlight.lua")
installPdf(ReaderHighlight, dofile(modules .. "pdf/selection.lua"), dofile(modules .. "pdf/note-placements.lua"))

local original_closeReader = ReaderUI.onClose
local function closeReader(self, full_refresh)
    -- Release the selection and notes before CloseDocument and document:close().
    Windows.closeChildren(self)
    return original_closeReader(self, full_refresh)
end

local function finishClose(reader, ok, ...)
    reader._kindle_closing_document = nil
    if not ok then error(..., 0) end
    return ...
end

function ReaderUI:onClose(full_refresh)
    if self._kindle_closing_document then return end
    self._kindle_closing_document = true
    return finishClose(self, pcall(closeReader, self, full_refresh))
end

function ReaderHighlight:removeBookNoteText(item)
    local ok, problem = pcall(self.writePdfAnnotation, self, "content", item, nil)
    if not ok then
        logger.warn("Unable to remove book note text", problem)
        local message = self.document._kindlehf_pdf_write_blocked
            and _("PDF changes could not be restored. Reopen this book to edit its notes.")
            or _("Could not remove the note text.")
        UIManager:show(InfoMessage:new{ text = message })
        return false
    end
    item.note = nil
    self.ui:handleEvent(Event:new("AnnotationsModified",
        { item, nb_highlights_added = 1, nb_notes_added = -1 }))
    if self.view.highlight.note_mark then UIManager:setDirty(self.dialog, "ui") end
    return true
end

local orig_showChooseHighlightDialog = ReaderHighlight.showChooseHighlightDialog

function ReaderHighlight:showChooseHighlightDialog(highlights)
    if not Annotations.allNoted(self.ui.annotation.annotations, highlights) then
        return orig_showChooseHighlightDialog(self, highlights)
    end
    self:_showNavigableNote(highlights, 1)
    return true
end

local orig_showHighlightNoteOrDialog = ReaderHighlight.showHighlightNoteOrDialog

function ReaderHighlight:showHighlightNoteOrDialog(index)
    local item = self.ui.annotation.annotations[index]
    if item.note then
        self:_showNavigableNote({ index }, 1)
        return true
    end
    return orig_showHighlightNoteOrDialog(self, index)
end

local original_showHighlightDialog = ReaderHighlight.showHighlightDialog
function ReaderHighlight:showHighlightDialog(index)
    local previous = UIManager:getTopmostVisibleWidget()
    original_showHighlightDialog(self, index)
    local menu = UIManager:getTopmostVisibleWidget()
    if not menu or menu == previous or menu.name ~= "edit_highlight_dialog" then return end
    local item = self.ui.annotation.annotations[index]
    for window in UIManager:topdown_widgets_iter() do
        if window.note_menu and window.annotation_item == item then
            -- Style → Highlight menu can reopen the same toolbar from the native flow.
            Windows.track(window, menu, "_highlight_menu")
            local close = menu.onCloseWidget
            function menu:onCloseWidget()
                close(self)
                if not Windows.isClosing(window) then window:onShow() end
            end
            UIManager:setDirty(self.dialog, "partial", window.frame.dimen)
            break
        end
    end
end

local function trackHighlightChild(open)
    return function(self, ...)
        local toolbar = UIManager:getTopmostVisibleWidget()
        local owner = toolbar and toolbar.name == "edit_highlight_dialog" and toolbar._kindle_dialog_owner
        open(self, ...)
        if not owner then return end
        local child = UIManager:getTopmostVisibleWidget()
        if child and child ~= toolbar then Windows.track(owner, child) end
    end
end

-- The native toolbar closes after each of these calls. Its replacements belong to Book note.
ReaderHighlight.showHighlightStyleDialog = trackHighlightChild(ReaderHighlight.showHighlightStyleDialog)
ReaderHighlight.showHighlightColorDialog = trackHighlightChild(ReaderHighlight.showHighlightColorDialog)
local showHighlightMenu = trackHighlightChild(ReaderHighlight.onShowHighlightMenu)
function ReaderHighlight:onShowHighlightMenu(...)
    if not self.ui or not self.ui.document or self.ui._kindle_closing_document then return end
    return showHighlightMenu(self, ...)
end

local function noteActions(reader)
    return {
        annotations = function() return reader.ui.annotation.annotations end,
        clearText = function(item) return reader:removeBookNoteText(item) end,
        delete = function(index) return reader:deleteHighlight(index) end,
        edit = function(index) reader:editNote(index) end,
        editMarker = function(index, saved) reader.ui.bookmark:setBookmarkNote(index, nil, nil, saved) end,
        refreshMarker = function()
            if reader.view.highlight.note_mark then UIManager:setDirty(reader.dialog, "ui") end
        end,
        editHighlight = function(index) reader:showHighlightDialog(index) end,
        open = function(indices, position) reader:_showNavigableNote(indices, position) end,
    }
end

function ReaderHighlight:_showNavigableNote(noted, nav_idx)
    local note = newNavigation(Annotations, noteActions(self), noted, nav_idx)
    if not note then return end
    local function previewPosition()
        return Annotations.previewPosition(note.item, self.ui.paging, self.ui.rolling)
    end
    local function anchor(viewer, current)
        if not current then return end
        if G_reader_settings:readSetting("highlight_dialog_position") == "gesture" then
            local boxes = self:getHighlightVisibleBoxes(current)
            if not boxes or #boxes == 0 then return end
        end
        return self:_getDialogAnchor(viewer, current)
    end
    showNote(self, note, previewPosition, anchor)
end

logger.info("Highlight navigation patch applied successfully")
