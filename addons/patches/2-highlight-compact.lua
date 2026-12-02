local ReaderHighlight = require("apps/reader/modules/readerhighlight")
local _ = require("gettext")
local C_ = _.pgettext
local UIManager = require("ui/uimanager")
local util = require("util")
local Event = require("ui/event")
local Notification = require("ui/widget/notification")
local logger = require("logger")
local Device = require("device")
local Screen = Device.screen
local Size = require("ui/size")
local Font = require("ui/font")
local TextWidget = require("ui/widget/textwidget")
local Button = require("ui/widget/button")
local ffiUtil = require("ffi/util")
local ButtonDialog = require("ui/widget/buttondialog")

local ICON_SIZE = Screen:scaleBySize(40)

local EXCLUDED_BUTTONS = {
    ["01_select"] = true,
    ["05_wikipedia"] = true,
    ["09_view_html"] = true,
}

local SHORT_LABELS = {
    ["Quick Define AI"]  = "QDef AI",
    ["Chat/Action AI"]   = "Chat AI",
    ["Translate AI"]      = "Transl AI",
    ["AI Wiki AI"]        = "AI Wiki",
}

local orig_init = ReaderHighlight.init
local orig_clear = ReaderHighlight.clear

function ReaderHighlight:clear(clear_id)
    if self.highlight_dialog then
        -- A dictionary close may deliver a delayed clear while the source menu is still open.
        if clear_id and clear_id == self.clear_id then
            self.clear_id = nil
        end
        return
    end
    return orig_clear(self, clear_id)
end

function ReaderHighlight:init()
    orig_init(self)

    self._highlight_buttons["01_select"] = nil
    self._highlight_buttons["02_highlight"] = nil
    self._highlight_buttons["03_copy"] = nil
    self._highlight_buttons["04_add_note"] = nil
    self._highlight_buttons["05_wikipedia"] = nil
    self._highlight_buttons["06_dictionary"] = nil
    self._highlight_buttons["07_translate"] = nil
    self._highlight_buttons["12_search"] = nil

    self._highlight_buttons["02_highlight"] = function(this)
        return {
            icon = "hl.lighten",
            icon_width = ICON_SIZE,
            icon_height = ICON_SIZE,
            enabled = this.hold_pos ~= nil,
            callback = function()
                this:saveHighlightFormatted(true)
                this:onClose()
            end,
        }
    end

    self._highlight_buttons["03_translate"] = function(this, index)
        return {
            icon = "hl.translate",
            icon_width = ICON_SIZE,
            icon_height = ICON_SIZE,
            callback = function()
                this:translate(index)
            end,
        }
    end

    self._highlight_buttons["04_note"] = function(this)
        return {
            icon = "hl.note",
            icon_width = ICON_SIZE,
            icon_height = ICON_SIZE,
            enabled = this.hold_pos ~= nil,
            callback = function()
                this:addNote()
                this:onClose()
            end,
        }
    end

    self._highlight_buttons["05_dict"] = function(this, index)
        return {
            icon = "hl.dict",
            icon_width = ICON_SIZE,
            icon_height = ICON_SIZE,
            callback = function()
                this:lookupDict(index)
                this:onClose(true) -- Keep the selection until the dictionary closes.
            end,
        }
    end

    self._highlight_buttons["06_search"] = function(this)
        return {
            icon = "hl.search",
            icon_width = ICON_SIZE,
            icon_height = ICON_SIZE,
            callback = function()
                this:onHighlightSearch()
            end,
        }
    end

    self._highlight_buttons["80_copy"] = function(this)
        return {
            text = C_("Text", "Copy"),
            font_size = 18,
            font_bold = false,
            enabled = Device:hasClipboard(),
            callback = function()
                Device.input.setClipboardText(util.cleanupSelectedText(this.selected_text.text))
                UIManager:show(Notification:new{
                    text = _("Selection copied to clipboard."),
                })
            end,
        }
    end
end

local function appendActionRows(rows, actions, width, target)
    local row = {}
    local min_cell_width = 0
    local separator = Size.line.medium
    for _, action in ipairs(actions) do
        local label_w, label_h = action.icon_width or Button.icon_width, action.icon_height or Button.icon_height
        if not action.icon and action.text then
            local label = TextWidget:new{
                text = action.text,
                face = Font:getFace(action.font_face or Button.text_font_face, action.font_size),
                bold = action.font_bold,
                lang = action.lang,
            }
            local size = label:getSize()
            label_w, label_h = size.w, size.h
            label:free()
        end
        local padding = action.align == "left" and Size.padding.large or Size.padding.button
        local min_width = math.max(target, label_w + 2 * padding, action.width or 0)
        if #row > 0 and math.max(min_cell_width, min_width) * (#row + 1) + separator * #row > width then
            table.insert(rows, row)
            row, min_cell_width = {}, 0
        end
        action.height = math.max(action.height or 0, label_h, target - 2 * Size.padding.buttontable)
        if action.width then
            action.width = math.min(width, min_width)
        end
        min_cell_width = math.max(min_cell_width, min_width)
        table.insert(row, action)
    end
    if #row > 0 then
        table.insert(rows, row)
    end
end

function ReaderHighlight:onShowHighlightMenu(index)
    if not self.selected_text then
        return
    end

    if self.highlight_dialog then
        UIManager:close(self.highlight_dialog)
    end

    local icon_buttons = {}
    local text_buttons = {}

    for idx, fn_button in ffiUtil.orderedPairs(self._highlight_buttons) do
        if not EXCLUDED_BUTTONS[idx] and not idx:find("eli5") then
            local button = fn_button(self, index)
            if button and (not button.show_in_highlight_dialog_func or button.show_in_highlight_dialog_func()) then
                if button.text then
                    button.text = button.text:gsub(" %(KOA%)$", " AI")
                    button.text = SHORT_LABELS[button.text] or button.text
                end
                if button.icon then
                    table.insert(icon_buttons, button)
                else
                    button.font_size = button.font_size or 18
                    button.font_bold = (button.font_bold ~= nil) and button.font_bold or false
                    table.insert(text_buttons, button)
                end
            end
        end
    end

    local width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
    local inner_width = width - 2 * (Size.border.window + Size.padding.button)
    local target = math.ceil(9.6 * (Device.display_dpi or Screen:getDPI()) / 25.4)
    local rows = {}
    appendActionRows(rows, icon_buttons, inner_width, target)
    appendActionRows(rows, text_buttons, inner_width, target)

    local dialog
    dialog = ButtonDialog:new{
        width = width,
        buttons = rows,
        onShow = function(shown_dialog)
            UIManager:setDirty(shown_dialog, function()
                -- Keep ReaderHighlight's no-merge waveform for the Sage.
                return "[ui]", shown_dialog:getContentSize()
            end)
        end,
        anchor = function()
            return self:_getHighlightAnchor(dialog, index)
        end,
        tap_close_callback = function()
            if self.highlight_dialog == dialog then
                self.highlight_dialog = nil
                if self.hold_pos then
                    self:clear()
                else
                    self.selected_text = nil
                end
            end
        end,
        onCloseWidget = function(closing_dialog)
            if self.highlight_dialog == closing_dialog then
                self.highlight_dialog = nil
            end
            return ButtonDialog.onCloseWidget(closing_dialog)
        end,
    }
    self.highlight_dialog = dialog
    UIManager:show(dialog)
end

function ReaderHighlight:addNote(text)
    local index = self:saveHighlightFormatted(true, "none", nil)
    if not index then return end
    if text then
        self:clear()
    end
    self:editNote(index, true, text)
end

local function getVisibleExtendedHighlightBounds(view, document, pages)
    local top, bottom
    for _, page in ipairs(view:getCurrentPageList()) do
        local part = pages[page]
        if part then
            local boxes = document:getPageBoxesFromPositions(page, part.pos0, part.pos1)
            for _, box in ipairs(boxes or {}) do
                local rect = view:pageToScreenTransform(page, box)
                if rect then
                    top = math.min(top or rect.y, rect.y)
                    bottom = math.max(bottom or rect.y + rect.h, rect.y + rect.h)
                end
            end
        end
    end
    return top, bottom
end

function ReaderHighlight:_getHighlightAnchor(dialog, index)
    local position = G_reader_settings:readSetting("highlight_dialog_position", "gesture")
    if position == "center" then return end
    local padding = Size.padding.small
    local dialog_box = dialog:getContentSize()
    local anchor_x = math.floor((self.screen_w - dialog_box.w) / 2)
    if position == "top" then
        return { x = anchor_x, y = padding, w = dialog_box.w, h = 0 }, true
    elseif position == "bottom" then
        return { x = anchor_x, y = self.screen_h - padding, w = dialog_box.w, h = 0 }
    end

    local annotation = index and self.ui.annotation.annotations[index]
    local selection = annotation or self.selected_text
    if not selection then return end

    local top, bottom
    if self.ui.paging and selection.ext then
        -- Each visible fragment has its own PDF page coordinate system.
        top, bottom = getVisibleExtendedHighlightBounds(self.view, self.document, selection.ext)
    else
        local boxes = index and self:getHighlightVisibleBoxes(index) or selection.sboxes or selection.pboxes
        for _, box in ipairs(boxes or {}) do
            local rect = box
            if self.ui.paging then
                rect = self.view:pageToScreenTransform(selection.pos0.page, box)
            end
            if rect then
                top = math.min(top or rect.y, rect.y)
                bottom = math.max(bottom or rect.y + rect.h, rect.y + rect.h)
            end
        end
    end
    if not top or bottom <= 0 or top >= self.screen_h then return end

    top = math.max(padding, math.min(self.screen_h - padding, top - padding))
    bottom = math.max(top, math.min(self.screen_h - padding, bottom + padding))
    -- MovableContainer tries the preferred side first, then the opposite side.
    -- When both sides overlap, it docks on the side with more free space.
    return { x = anchor_x, y = top, w = dialog_box.w, h = bottom - top }, true
end

function ReaderHighlight:saveHighlightFormatted(extend_to_sentence, hlStyle, hlColor)
    logger.dbg("save highlight")
    if self.hold_pos and not self.selected_text then
        self:highlightFromHoldPos()
    end
    if self.selected_text and self.selected_text.pos0 and self.selected_text.pos1 then
        local pg_or_xp
        if self.ui.rolling then
            if extend_to_sentence then
                local extended_text = self.ui.document:extendXPointersToSentenceSegment(self.selected_text.pos0, self.selected_text.pos1)
                if extended_text then
                    self.selected_text = extended_text
                end
            end
            pg_or_xp = self.selected_text.pos0
        else
            pg_or_xp = self.selected_text.pos0.page
        end
        local note_only = hlStyle == "none"
        local item = {
            page = self.ui.paging and self.selected_text.pos0.page or self.selected_text.pos0,
            pos0 = self.selected_text.pos0,
            pos1 = self.selected_text.pos1,
            text = util.cleanupSelectedText(self.selected_text.text),
            datetime = not note_only and self.selected_text.datetime or nil,
            drawer = hlStyle or self.selected_text.drawer or self.view.highlight.saved_drawer,
            color = not note_only and (hlColor or self.selected_text.color or self.view.highlight.saved_color) or nil,
            note = not note_only and self.selected_text.note or nil,
            chapter = table.concat(self.ui.toc:getFullTocTitleByPage(pg_or_xp), " \u{25b8} "),
        }
        if self.ui.paging then
            item.pboxes = self.selected_text.pboxes
            item.ext = self.selected_text.ext
            if item.drawer ~= "none" then
                self:writePdfAnnotation("save", item)
            end
        end
        local idx = self.ui.annotation:addItem(item)
        self.view.footer:maybeUpdateFooter()
        self.ui:handleEvent(Event:new("AnnotationsModified",
            { item, nb_highlights_added = 1, index_modified = idx, modify_datetime = not note_only and self.selected_text.is_extended }))
        return idx
    end
end
