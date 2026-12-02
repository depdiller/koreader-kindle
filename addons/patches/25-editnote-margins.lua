local logger = require("logger")
logger.info("Applying edit-note margins patch")

local InputDialog = require("ui/widget/inputdialog")
local TextViewer = require("ui/widget/textviewer")
local Size = require("ui/size")
local ReaderBookmark = require("apps/reader/modules/readerbookmark")
local Device = require("device")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local Screen = Device.screen

local NoteInputDialog = InputDialog:extend{}

function NoteInputDialog:init()
    self.screen_margin = Screen:scaleBySize(15)
    local width = math.floor(Screen:getWidth() * 0.9)
    if self.width ~= width then
        self.width = width
        self.text_width = nil
    end
    self._note_target = math.ceil(9.6 * (Device.display_dpi or Screen:getDPI()) / 25.4)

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
    local arrow_width = math.min(self._note_target, math.floor(row_width / #row))
    for _, button in ipairs(row) do
        button.height = self._note_target - 2 * Size.padding.buttontable
        button.font_bold = button.is_enter_default == true
        if button.id == "up" or button.id == "down" then
            button.width = arrow_width
        end
    end
end

local orig_showBookmarkDetails = ReaderBookmark.showBookmarkDetails
function ReaderBookmark:showBookmarkDetails(item_or_index)
    local orig_new = TextViewer.new
    TextViewer.new = function(cls, opts)
        TextViewer.new = orig_new
        local target = math.ceil(9.6 * (Device.display_dpi or Screen:getDPI()) / 25.4)
        local button_height = target - 2 * Size.padding.buttontable
        for _, row in ipairs(opts.buttons_table) do
            for _, button in ipairs(row) do
                button.height = button_height
                button.font_bold = false
            end
        end
        return orig_new(cls, opts)
    end
    local ok, result = pcall(orig_showBookmarkDetails, self, item_or_index)
    TextViewer.new = orig_new
    if not ok then error(result, 0) end
    return result
end

local function sameBookmarkAnnotation(item, annotation)
    return annotation and item.drawer == annotation.drawer and item.color == annotation.color
        and item.note == annotation.note and item.text_orig == (annotation.text or "")
end

local function findMatchingBookmarkAnnotation(item, annotations, matchesPosition, assigned)
    for index, annotation in ipairs(annotations) do
        if not (assigned and assigned[annotation]) and sameBookmarkAnnotation(item, annotation)
                and matchesPosition(item, annotation) then
            return index
        end
    end
end

local orig_getBookmarkItemIndex = ReaderBookmark.getBookmarkItemIndex
function ReaderBookmark:getBookmarkItemIndex(item)
    local index = orig_getBookmarkItemIndex(self, item)
    if not self.bookmark_menu or not item.idx or not item.drawer then return index end

    local source = self.ui.annotation
    if sameBookmarkAnnotation(item, source.annotations[index]) then return index end
    -- Date sorting and filters can return another annotation at the same position and second.
    return findMatchingBookmarkAnnotation(item, source.annotations, source:getMatchFunc()) or index
end

local function getRemoveBookmarkCallback()
    local details = UIManager:getTopmostVisibleWidget()
    if not details or details.text_type ~= "bookmark" then return end
    local remove_text = _("Remove bookmark")
    for _, row in ipairs(details.buttons_table or {}) do
        for _, button in ipairs(row) do
            if button.text == remove_text and button.enabled then
                return button.callback
            end
        end
    end
end

local orig_setBookmarkNote = ReaderBookmark.setBookmarkNote
function ReaderBookmark:setBookmarkNote(item_or_index, is_new_note, new_note, caller_callback)
    local orig_new = InputDialog.new
    InputDialog.new = function(_, opts)
        InputDialog.new = orig_new
        local dialog
        local index = self.bookmark_menu and self:getBookmarkItemIndex(item_or_index) or item_or_index
        local annotation = self.ui.annotation.annotations[index]
        if annotation and annotation.drawer == "none"
                and (not self.bookmark_menu or sameBookmarkAnnotation(item_or_index, annotation)) then
            local remove = not is_new_note and getRemoveBookmarkCallback()
            if is_new_note or remove then
                local cancel = opts.buttons[1][1].callback
                local save_button = opts.buttons[1][3]
                local save = save_button.callback
                save_button.callback = function()
                    if dialog:getInputText() ~= "" then return save() end
                    if is_new_note then return cancel() end
                    UIManager:close(dialog)
                    return remove()
                end
            end
        end
        dialog = orig_new(NoteInputDialog, opts)
        return dialog
    end
    local ok, err = pcall(orig_setBookmarkNote, self, item_or_index, is_new_note, new_note, caller_callback)
    InputDialog.new = orig_new
    if not ok then error(err) end
end

local function snapshotNoteTargets(bookmark, rows)
    local source = bookmark.ui.annotation
    local matchesPosition = source:getMatchFunc()
    local targets, assigned = {}, {}
    for _, row in ipairs(rows) do
        if row.dim and row.note then
            local target = source.annotations[bookmark:getBookmarkItemIndex(row)]
            if not sameBookmarkAnnotation(row, target) or assigned[target] then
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
    annotation.note = nil
    self.ui:handleEvent(Event:new("AnnotationsModified",
        { annotation, nb_highlights_added = 1, nb_notes_added = -1 }))
end

logger.info("Edit-note margins patch applied successfully")
