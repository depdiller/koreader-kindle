local logger = require("logger")
logger.info("Applying edit-note margins patch")

local InputDialog = require("ui/widget/inputdialog")
local TextViewer = require("ui/widget/textviewer")
local ReaderBookmark = require("apps/reader/modules/readerbookmark")
local ReaderHighlight = require("apps/reader/modules/readerhighlight")
local UIManager = require("ui/uimanager")
local Windows = require("kindle_dialog_ownership")

local modules = require("datastorage"):getDataDir() .. "/patches/kindlehf/notes/"
local Annotations = dofile(modules .. "annotations.lua")
local Editor = dofile(modules .. "editor.lua")
local Details = dofile(modules .. "details.lua")
local newInput = dofile(modules .. "input-dialog.lua")

-- Intercept only the first widget created by the native method. Nested
-- dialogs must see the real constructor, including on an exceptional path.
local function withConstructor(widget, construct, open, ...)
    local previous, original = rawget(widget, "new"), widget.new
    rawset(widget, "new", function(cls, opts)
        rawset(widget, "new", previous)
        return construct(original, cls, opts)
    end)
    local ok, result = pcall(open, ...)
    rawset(widget, "new", previous)
    if not ok then error(result, 0) end
    return result
end

local orig_bookmark_init = ReaderBookmark.init
function ReaderBookmark:init()
    if not G_reader_settings:isTrue("bookmarks_preview_default_set") then
        if not G_reader_settings:has("bookmarks_items_max_lines") then
            G_reader_settings:saveSetting("bookmarks_items_max_lines", 3)
        end
        G_reader_settings:makeTrue("bookmarks_preview_default_set")
    end
    return orig_bookmark_init(self)
end

local function prepareMarkerDeletion(bookmark, menu, item)
    local target = menu and bookmark.ui.annotation.annotations[bookmark:getBookmarkItemIndex(item)] or item
    return function()
        local index = Annotations.indexOf(bookmark.ui.annotation.annotations, target)
        if not index then return end
        local row = menu and Annotations.indexOf(menu.item_table, item)
        if menu and not row then return end
        bookmark:removeItem(item, index)
        if menu then
            table.remove(menu.item_table, row)
            bookmark:updateBookmarkList(menu.item_table, -1)
        end
    end
end

local orig_showBookmarkDetails = ReaderBookmark.showBookmarkDetails
function ReaderBookmark:showBookmarkDetails(item_or_index)
    local bm_menu = self.bookmark_menu and self.bookmark_menu[1]
    local item = bm_menu and item_or_index or self.ui.annotation.annotations[item_or_index]
    local top = UIManager:getTopmostVisibleWidget()
    local note = not bm_menu and top and (top.note_menu and top or top._kindle_dialog_owner)
    if note and not note.note_menu then note = nil end
    local window = {
        note = note,
        ui = self.ui,
        item = item,
        prepareDelete = function() return prepareMarkerDeletion(self, bm_menu, item) end,
    }
    local function construct(new, cls, opts)
        return Details.construct(window, new, cls, opts)
    end
    local result = withConstructor(TextViewer, construct, orig_showBookmarkDetails, self, item_or_index)
    Details.track(window)
    return result
end

local orig_editHighlightedText = ReaderBookmark.editHighlightedText
function ReaderBookmark:editHighlightedText(item_or_index, caller_callback)
    local details = UIManager:getTopmostVisibleWidget()
    if not (details and details.note_editor_owner) then
        return orig_editHighlightedText(self, item_or_index, caller_callback)
    end
    local editor, saved
    local function construct(new, cls, opts)
        local save_button = opts.buttons[1][2]
        local save = save_button.callback
        save_button.callback = function()
            saved = false
            save()
            -- Native Save closes the editor after calling back. Wait for that close before replacing its owner.
            if saved then caller_callback() end
        end
        editor = new(cls, opts)
        return editor
    end
    local result = withConstructor(InputDialog, construct, orig_editHighlightedText,
        self, item_or_index, function() saved = true end)
    if editor then Windows.track(details, editor) end
    return result
end

local orig_getBookmarkItemIndex = ReaderBookmark.getBookmarkItemIndex
function ReaderBookmark:getBookmarkItemIndex(item)
    local index = orig_getBookmarkItemIndex(self, item)
    if not self.bookmark_menu or not item.drawer then return index end

    local source = self.ui.annotation
    return Annotations.match(item, source.annotations, source:getMatchFunc(), index) or index
end

local orig_editNote = ReaderHighlight.editNote
function ReaderHighlight:editNote(index, is_new_note, text, owner)
    if not owner then return orig_editNote(self, index, is_new_note, text) end
    local function refreshNoteMarker()
        if self.view.highlight.note_mark then UIManager:setDirty(self.dialog, "ui") end
    end
    return self.ui.bookmark:setBookmarkNote(index, is_new_note, text, refreshNoteMarker, owner)
end

local function editorOwner(ui, owner)
    if owner then
        if owner ~= ui and not owner._kindle_dialog_owner then
            -- Close both the editor and its result before tearing down the book.
            Windows.track(ui, owner)
        end
        return owner
    end
    local top = UIManager:getTopmostVisibleWidget()
    if top and top.name == "edit_highlight_dialog" then top = top._kindle_dialog_owner end
    return top and (top.note_menu or top.note_editor_owner) and top or ui
end

local orig_setBookmarkNote = ReaderBookmark.setBookmarkNote
function ReaderBookmark:setBookmarkNote(item_or_index, is_new_note, new_note, caller_callback, owner)
    local context = {
        ui = self.ui,
        is_new = is_new_note,
        removeFromDetails = not is_new_note and Details.removeCallback(),
        owner = editorOwner(self.ui, owner),
    }
    local function construct(new, _, opts)
        local index = self.bookmark_menu and self:getBookmarkItemIndex(item_or_index) or item_or_index
        local annotation = self.ui.annotation.annotations[index]
        context.annotation = annotation
        if annotation and is_new_note then
            context.discard = function()
                local current = Annotations.indexOf(self.ui.annotation.annotations, annotation)
                if current then self:removeItemByIndex(current) end
            end
        end
        return newInput(new, opts, context, Editor)
    end
    withConstructor(InputDialog, construct, orig_setBookmarkNote,
        self, item_or_index, is_new_note, new_note, caller_callback)
end

local function getDeletionIndex(bookmark, item)
    local menu = bookmark.bookmark_menu
    if not menu then return bookmark:getBookmarkItemIndex(item) end

    local source = bookmark.ui.annotation
    local targets = menu._note_deletion_targets
    if not targets then
        targets = Annotations.snapshot(menu[1].item_table, source.annotations, source:getMatchFunc(),
            function(row) return bookmark:getBookmarkItemIndex(row) end)
        menu._note_deletion_targets = targets
    end
    local annotation = targets[item]
    if not annotation then return end
    return Annotations.indexOf(source.annotations, annotation, source:getItemIndex(annotation))
end

function ReaderBookmark:deleteItemNote(item)
    local index = getDeletionIndex(self, item)
    local annotation = self.ui.annotation.annotations[index]
    if not annotation or not annotation.note then return end
    if annotation.drawer == "none" then
        return self:removeItem(item, index)
    end
    self.ui.highlight:removeBookNoteText(annotation)
end

logger.info("Edit-note margins patch applied successfully")
