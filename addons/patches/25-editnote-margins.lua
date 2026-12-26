local logger = require("logger")
logger.info("Applying edit-note margins patch")

local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local TextViewer = require("ui/widget/textviewer")
local Size = require("ui/size")
local ReaderBookmark = require("apps/reader/modules/readerbookmark")
local ReaderHighlight = require("apps/reader/modules/readerhighlight")
local Device = require("device")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local Screen = Device.screen
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")
local bookPassage = require("kindle_book_passage")

local NoteInputDialog = InputDialog:extend{}

function NoteInputDialog:onCloseWidget()
    bookPassage.close(self)
    bookPassage.closeConfirmation(self)
    InputDialog.onCloseWidget(self)
    local discard = self.discard_draft
    if discard then discard() end
    self.discard_draft = nil
end

function NoteInputDialog:init()
    self.screen_margin = Screen:scaleBySize(15)
    local width = math.floor(Screen:getWidth() * 0.9)
    if self.width ~= width then
        self.width = width
        self.text_width = nil
    end
    self._note_target = Layout.target()

    local real_getHeight = Screen.getHeight
    Screen.getHeight = function(s) return real_getHeight(s) - 2 * self.screen_margin end
    local ok, err = pcall(InputDialog.init, self)
    Screen.getHeight = real_getHeight
    if not ok then error(err, 0) end

    local real_h = real_getHeight(Screen)
    self.screen_height = real_h
    local kb_h = self.keyboard_visible and self._input_widget:getKeyboardDimen().h or 0
    self[1].dimen.h = real_h - kb_h
    if self.ges_events and self.ges_events.Tap then
        self.ges_events.Tap[1].range.h = real_h
    end
end

function NoteInputDialog:_addScrollButtons(nav_bar)
    InputDialog._addScrollButtons(self, nav_bar)
    local row = self.buttons[1]
    local row_width = self.width - 2 * self.button_padding
    local height = self._note_target - 2 * Size.padding.buttontable
    local source_row = self.buttons[2]
    -- Reserve square scroll buttons, then measure the text actions with the remaining width.
    local actions, arrows = {}, {}
    for _, button in ipairs(row) do
        button.height = height
        button.font_bold = button.is_enter_default == true
        button.width = nil
        local group = (button.id == "up" or button.id == "down") and arrows or actions
        group[#group + 1] = button
    end
    for _, button in ipairs(arrows) do
        Layout.compactTrigger(button)
        button.width = self._note_target
    end
    if source_row then actions[#actions + 1] = source_row[1] end
    if Layout.fit(actions, row_width - #arrows * (self._note_target + Size.line.medium)) then
        for _, button in ipairs(arrows) do actions[#actions + 1] = button end
        row = actions
        self.buttons[1] = row
        self.buttons[2] = nil
    end
    Layout.styleToolbar(row)
    if #arrows > 0 and #row > #arrows then
        row[#row - #arrows].no_vertical_sep = false
    end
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

local orig_showBookmarkDetails = ReaderBookmark.showBookmarkDetails
function ReaderBookmark:showBookmarkDetails(item_or_index)
    local bm_menu = self.bookmark_menu and self.bookmark_menu[1]
    local item = bm_menu and item_or_index or self.ui.annotation.annotations[item_or_index]
    local top = UIManager:getTopmostVisibleWidget()
    local note = not bm_menu and top and (top.note_menu and top or top._kindle_dialog_owner)
    if note and not note.note_menu then note = nil end
    local details
    local orig_new = TextViewer.new
    TextViewer.new = function(cls, opts)
        TextViewer.new = orig_new
        if note then
            local go_to_bookmark = opts.buttons_table[4][1]
            local go = go_to_bookmark.callback
            go_to_bookmark.callback = function()
                go()
                note:onClose()
            end
        end
        local target = Layout.target()
        local button_height = target - 2 * Size.padding.buttontable
        for _, row in ipairs(opts.buttons_table) do
            for _, button in ipairs(row) do
                button.height = button_height
                button.font_bold = false
            end
        end
        local actions = opts.buttons_table[3]
        local remove = actions[1]
        local open = remove.callback
        remove.callback = function()
            open()
            local confirmation = UIManager:getTopmostVisibleWidget()
            if getmetatable(confirmation) == ConfirmBox then
                local confirm = confirmation.ok_callback
                confirmation.ok_callback = function()
                    -- Native confirmation closes itself after removing the annotation and its Details.
                    Windows.detach(confirmation)
                    return confirm()
                end
                Windows.track(details, confirmation)
            end
        end
        if item and (item.drawer or item.note) then
            opts.book_title = (self.ui.doc_props or {}).display_title
            opts.book_passage = item.text_orig or item.text
            opts.text = item.note or ""
            opts.show_menu = false
            opts.passage_replaces_close = true
            opts.alignment = "left"
            opts.auto_para_direction = true
            actions[2].font_bold = true
            local width = opts.width or Screen:getWidth() - Screen:scaleBySize(30)
            local dock_width = width - 2 * TextViewer.button_padding
            if item.note and item.drawer == "none" and remove.enabled then
                local target = bm_menu and self.ui.annotation.annotations[self:getBookmarkItemIndex(item)] or item
                local function removeNote()
                    if not Windows.isActive(details) then return end
                    UIManager:close(details)
                    local current, row
                    for i, annotation in ipairs(self.ui.annotation.annotations) do
                        if annotation == target then current = i break end
                    end
                    if not current then return end
                    if bm_menu then
                        for i, entry in ipairs(bm_menu.item_table) do
                            if entry == item then row = i break end
                        end
                        if not row then return end
                    end
                    self:removeItem(item, current)
                    if bm_menu then
                        table.remove(bm_menu.item_table, row)
                        self:updateBookmarkList(bm_menu.item_table, -1)
                    end
                end
                remove.text = _("Remove note…")
                remove.callback = function(confirmed)
                    if confirmed == true then return removeNote() end
                    bookPassage.confirm(details, {
                        text = _("Remove this note?"),
                        ok_text = _("Remove"),
                        ok_callback = removeNote,
                    })
                end
            elseif item.note then
                remove.text = _("Remove annotation…")
            end
            Layout.fit(actions, dock_width)
            cls = bookPassage.viewer
        end
        details = orig_new(cls, opts)
        return details
    end
    local ok, result = pcall(orig_showBookmarkDetails, self, item_or_index)
    TextViewer.new = orig_new
    if not ok then error(result, 0) end
    if details then
        details.note_editor_owner = true
        Windows.track(note or self.ui, details)
    end
    return result
end

local orig_editHighlightedText = ReaderBookmark.editHighlightedText
function ReaderBookmark:editHighlightedText(item_or_index, caller_callback)
    local details = UIManager:getTopmostVisibleWidget()
    if not (details and details.note_editor_owner) then
        return orig_editHighlightedText(self, item_or_index, caller_callback)
    end
    local editor, saved
    local orig_new = InputDialog.new
    InputDialog.new = function(cls, opts)
        InputDialog.new = orig_new
        local save_button = opts.buttons[1][2]
        local save = save_button.callback
        save_button.callback = function()
            saved = false
            save()
            -- Native Save closes the editor after calling back. Wait for that close before replacing its owner.
            if saved then caller_callback() end
        end
        editor = orig_new(cls, opts)
        return editor
    end
    local ok, result = pcall(orig_editHighlightedText, self, item_or_index, function() saved = true end)
    InputDialog.new = orig_new
    if not ok then error(result, 0) end
    if editor then Windows.track(details, editor) end
    return result
end

local function sameBookmarkAnnotation(item, annotation, matchesPosition)
    return annotation and item.drawer == annotation.drawer and item.color == annotation.color
        and item.note == annotation.note and item.text_orig == (annotation.text or "")
        and matchesPosition(item, annotation)
end

local function findMatchingBookmarkAnnotation(item, annotations, matchesPosition, assigned)
    for index, annotation in ipairs(annotations) do
        if not (assigned and assigned[annotation]) and sameBookmarkAnnotation(item, annotation, matchesPosition) then
            return index
        end
    end
end

local orig_getBookmarkItemIndex = ReaderBookmark.getBookmarkItemIndex
function ReaderBookmark:getBookmarkItemIndex(item)
    local index = orig_getBookmarkItemIndex(self, item)
    if not self.bookmark_menu or not item.drawer then return index end

    local source = self.ui.annotation
    local matchesPosition = source:getMatchFunc()
    if sameBookmarkAnnotation(item, source.annotations[index], matchesPosition) then return index end
    -- Bulk selection includes rows that have no rendered index. Position alone can match another note.
    return findMatchingBookmarkAnnotation(item, source.annotations, matchesPosition) or index
end

local function getRemoveBookmarkCallback()
    local details = UIManager:getTopmostVisibleWidget()
    if not details or details.text_type ~= "bookmark" then return end
    local remove_text = _("Remove bookmark")
    local remove_note = _("Remove note…")
    for _, row in ipairs(details.buttons_table or {}) do
        for _, button in ipairs(row) do
            if (button.text == remove_text or button.text == remove_note) and button.enabled then
                return button.callback
            end
        end
    end
end

local orig_editNote = ReaderHighlight.editNote
function ReaderHighlight:editNote(index, is_new_note, text, owner)
    if not owner then return orig_editNote(self, index, is_new_note, text) end
    local function refreshNoteMarker()
        if self.view.highlight.note_mark then UIManager:setDirty(self.dialog, "ui") end
    end
    return self.ui.bookmark:setBookmarkNote(index, is_new_note, text, refreshNoteMarker, owner)
end

-- Only this editor's keyboard is part of the same cancel repaint. Keep the
-- native close event (input method, focus and visibility) and fullscreen policy.
local function cancelEditor(dialog)
    local keyboard = dialog._input_widget and dialog._input_widget.keyboard
    if dialog.fullscreen or not keyboard or not keyboard._refresh or not UIManager:isWidgetShown(keyboard) then
        return UIManager:close(dialog, "ui")
    end
    local previous, refresh = rawget(keyboard, "_refresh"), keyboard._refresh
    keyboard._refresh = function(kb, _, fullscreen) return refresh(kb, false, fullscreen) end
    local ok, err = pcall(UIManager.close, UIManager, dialog, "ui")
    keyboard._refresh = previous
    if not ok then error(err, 0) end
end

local orig_setBookmarkNote = ReaderBookmark.setBookmarkNote
function ReaderBookmark:setBookmarkNote(item_or_index, is_new_note, new_note, caller_callback, owner)
    local remove_from_details = not is_new_note and getRemoveBookmarkCallback()
    if owner then
        if owner ~= self.ui and not owner._kindle_dialog_owner then
            -- The editor belongs to the result, but both must close before the book is torn down.
            Windows.track(self.ui, owner)
        end
    else
        local top = UIManager:getTopmostVisibleWidget()
        if top and top.name == "edit_highlight_dialog" then top = top._kindle_dialog_owner end
        owner = top and (top.note_menu or top.note_editor_owner) and top or self.ui
    end
    local dialog
    local orig_new = InputDialog.new
    InputDialog.new = function(_class, opts)
        InputDialog.new = orig_new
        local discard
        local index = self.bookmark_menu and self:getBookmarkItemIndex(item_or_index) or item_or_index
        local annotation = self.ui.annotation.annotations[index]
        if annotation then
            local row = opts.buttons[1]
            if is_new_note then
                -- Native Cancel only removes the temporary annotation on an explicit cancel.
                -- Resolve it by identity even if another annotation moved its old index.
                discard = function()
                    for i, current in ipairs(self.ui.annotation.annotations) do
                        if current == annotation then
                            self:removeItemByIndex(i)
                            break
                        end
                    end
                end
            end
            -- The temporary highlight can extend past both editor and keyboard.
            -- Repaint the full page without asking for a flashing waveform.
            local function cancel() cancelEditor(dialog) end
            row[1].callback = cancel
            local save_button = row[3]
            local save = save_button.callback
            local previous = annotation.note
            if annotation.text and annotation.text ~= "" then
                opts.buttons[2] = { {
                    text = _("Book passage…"),
                    id = "book_passage",
                    font_bold = false,
                    height = Layout.buttonHeight(),
                    callback = function() bookPassage.show(annotation.text, dialog) end,
                } }
            end
            save_button.text = _("Save note")
            save_button.callback = function()
                local function saveDraft()
                    dialog.discard_draft = nil
                    local ok, err = pcall(save)
                    if ok then return end
                    if not UIManager:isWidgetShown(dialog) then error(err, 0) end
                    if annotation.note ~= previous then
                        -- Persistence succeeded. A downstream controller failed while publishing the change.
                        UIManager:close(dialog)
                        error(err, 0)
                    end
                    dialog.discard_draft = discard
                    logger.warn("Unable to save book note", err)
                    local document = self.ui.document
                    local message = document and document._kindlehf_pdf_write_blocked
                        and _("PDF changes could not be restored. Copy your draft before reopening the book.")
                        or _("Could not save this note. Your draft is still open.")
                    UIManager:show(InfoMessage:new{ text = message })
                end
                if dialog:getInputText() ~= "" then return saveDraft() end
                if is_new_note and annotation.drawer == "none" then return cancel() end
                if not previous or previous == "" then return saveDraft() end
                local note_only = annotation.drawer == "none"
                bookPassage.confirm(dialog, {
                    text = note_only and _("Remove this note?") or _("Remove the note text and keep the highlight?"),
                    ok_text = _("Remove"),
                    ok_callback = function()
                        if note_only and remove_from_details then
                            UIManager:close(dialog)
                            return remove_from_details(true)
                        end
                        saveDraft()
                    end,
                })
            end
        end
        dialog = orig_new(NoteInputDialog, opts)
        dialog.discard_draft = discard
        Windows.track(owner, dialog)
        return dialog
    end
    local ok, err = pcall(orig_setBookmarkNote, self, item_or_index, is_new_note, new_note, caller_callback)
    InputDialog.new = orig_new
    if not ok then error(err, 0) end
end

local function snapshotNoteTargets(bookmark, rows)
    local source = bookmark.ui.annotation
    local matchesPosition = source:getMatchFunc()
    local targets, assigned = {}, {}
    for _, row in ipairs(rows) do
        if row.dim and row.note then
            local target = source.annotations[bookmark:getBookmarkItemIndex(row)]
            if not sameBookmarkAnnotation(row, target, matchesPosition) or assigned[target] then
                local index = findMatchingBookmarkAnnotation(row, source.annotations, matchesPosition, assigned)
                target = source.annotations[index]
            end
            if target then
                targets[row] = target
                assigned[target] = true
            end
        end
    end
    return targets
end

local function getDeletionIndex(bookmark, item)
    local menu = bookmark.bookmark_menu
    if not menu then return bookmark:getBookmarkItemIndex(item) end

    local source = bookmark.ui.annotation
    local targets = menu._note_deletion_targets
    if not targets then
        -- The stock bulk action visits selected menu rows in order. Resolve them before deleting any row.
        targets = snapshotNoteTargets(bookmark, menu[1].item_table)
        menu._note_deletion_targets = targets
    end
    local annotation = targets[item]
    if not annotation then return end
    local index = source:getItemIndex(annotation)
    if source.annotations[index] == annotation then return index end
    for i, current in ipairs(source.annotations) do
        if current == annotation then return i end
    end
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
