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

local EXCLUDED_BUTTONS = {
    ["01_select"] = true,
    ["05_wikipedia"] = true,
    ["09_view_html"] = true,
}

local orig_init = ReaderHighlight.init
local orig_clear = ReaderHighlight.clear
local orig_onClose = ReaderHighlight.onClose
local orig_onHighlightSearch = ReaderHighlight.onHighlightSearch

local function closeMenuForAction(highlight)
    local dialog = highlight.highlight_dialog
    highlight.highlight_dialog = nil
    if dialog then UIManager:close(dialog) end
end

local function closeMenuWidget(highlight, dialog)
    if highlight.highlight_dialog == dialog then
        highlight.highlight_dialog = nil
        highlight:clear()
        highlight.selected_text = nil
    end
    return ButtonDialog.onCloseWidget(dialog)
end

function ReaderHighlight:onClose(keep_highlight)
    closeMenuForAction(self)
    return orig_onClose(self, keep_highlight)
end

function ReaderHighlight:onHighlightSearch()
    closeMenuForAction(self)
    return orig_onHighlightSearch(self)
end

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
            text = _("Highlight"),
            enabled = this.hold_pos ~= nil,
            callback = function()
                this:saveHighlightFormatted(true)
                this:onClose()
            end,
        }
    end

    self._highlight_buttons["03_translate"] = function(this, index)
        return {
            text = _("Translate"),
            callback = function()
                this:translate(index)
            end,
        }
    end

    self._highlight_buttons["04_note"] = function(this)
        return {
            text = _("Add note…"),
            enabled = this.hold_pos ~= nil,
            callback = function()
                this:addNote()
                this:onClose()
            end,
        }
    end

    self._highlight_buttons["05_dict"] = function(this, index)
        return {
            text = _("Dictionary"),
            callback = function()
                this:lookupDict(index)
                this:onClose(true) -- Keep the selection until the dictionary closes.
            end,
        }
    end

    self._highlight_buttons["06_search"] = function(this)
        return {
            text = _("Find in book"),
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

-- ButtonTable takes explicit pixel widths and puts padding outside its height override.
local function fitActionRow(actions, width, target)
    local available = width - Size.line.medium * (#actions - 1)
    local widths, total = {}, 0
    for i, action in ipairs(actions) do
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
        widths[i] = math.max(target, label_w + 2 * padding)
        total = total + widths[i]
        action.height = math.max(label_h, target - 2 * Size.padding.buttontable)
    end
    if total > available then return end
    for i, action in ipairs(actions) do
        local remainder = available - total
        action.width = widths[i] + math.floor(i * remainder / #actions)
            - math.floor((i - 1) * remainder / #actions)
    end
    return actions
end

-- Shared by the selection actions attached to reader result windows.
local action_layout = {}

function action_layout.target()
    return math.ceil(9.6 * (Device.display_dpi or Screen:getDPI()) / 25.4)
end

function action_layout.fit(actions, width)
    return fitActionRow(actions, width, action_layout.target())
end

function action_layout.menu(actions, width)
    local inner = width - 2 * (Size.border.window + Size.padding.button)
    local rows, row = {}, {}
    for _, action in ipairs(actions) do
        action.font_size = action.font_size or 18
        action.font_bold = false
        table.insert(row, action)
        if #row > 1 and not action_layout.fit(row, inner) then
            table.remove(row)
            action_layout.fit(row, inner)
            table.insert(rows, row)
            row = { action }
        end
    end
    if #row > 0 then
        action_layout.fit(row, inner)
        table.insert(rows, row)
    end
    return rows, width
end

package.loaded.kindle_action_layout = action_layout

local function getAssistantRole(id)
    if id == "koassistant_dialog" then return "ask" end
    if id:match("^90_%d+_koassistant_quick_define$") then return "definition" end
    if id:match("^90_%d+_koassistant_explain$") then return "explain" end
end

function ReaderHighlight:onShowHighlightMenu(index)
    if not self.selected_text then return end
    closeMenuForAction(self)

    local width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
    local inner_width = width - 2 * (Size.border.window + Size.padding.button)
    local target = math.ceil(9.6 * (Device.display_dpi or Screen:getDPI()) / 25.4)
    local primary, tools, ai, extra_ai, controls = {}, {}, {}, {}, {}
    local ai_labels = { definition = _("AI Definition"), explain = _("Explain"), ask = _("→ Ask AI…") }
    for id, factory in ffiUtil.orderedPairs(self._highlight_buttons) do
        if not EXCLUDED_BUTTONS[id] then
            local button = factory(self, index)
            if button and (not button.show_in_highlight_dialog_func or button.show_in_highlight_dialog_func()) then
                button.font_size = button.font_size or 18
                button.font_bold = false
                local role = getAssistantRole(id)
                if role then
                    button.text = ai_labels[role]
                    ai[role] = button
                elseif id:match("^90_%d+_koassistant_") then
                    button.text = button.text and button.text:gsub(" %(KOA%)$", "")
                    table.insert(extra_ai, button)
                elseif id == "05_dict" or id == "03_translate" or id == "04_note" or id == "80_copy" then
                    controls[id] = button
                else
                    table.insert(tools, button)
                end
            end
        end
    end
    for _, id in ipairs({ "05_dict", "03_translate", "04_note", "80_copy" }) do
        if controls[id] then table.insert(primary, controls[id]) end
    end

    local function openActions(actions)
        self:onClose(true)
        local menu
        local rows = {}
        for _, action in ipairs(actions) do
            local item = {}
            for key, value in pairs(action) do item[key] = value end
            item.width = nil
            fitActionRow({ item }, inner_width, target)
            item.height = math.max(item.height or 0, target - 2 * Size.padding.buttontable)
            table.insert(rows, { item })
        end
        table.insert(rows, {{ text = _("Back"), height = target - 2 * Size.padding.buttontable,
            callback = function() self:onShowHighlightMenu(index) end }})
        menu = ButtonDialog:new{
            width = width,
            buttons = rows,
            onShow = function(shown_dialog)
                UIManager:setDirty(shown_dialog, function() return "[ui]", shown_dialog:getContentSize() end)
            end,
            anchor = function() return self:_getHighlightAnchor(menu, index) end,
            tap_close_callback = function()
                if self.highlight_dialog == menu then
                    self.highlight_dialog = nil
                    self:onShowHighlightMenu(index)
                end
            end,
            onCloseWidget = function(closing)
                return closeMenuWidget(self, closing)
            end,
        }
        self.highlight_dialog = menu
        UIManager:show(menu)
    end

    local ai_row, ai_actions = {}, {}
    for _, role in ipairs({ "definition", "explain", "ask" }) do
        if ai[role] then
            table.insert(ai_row, ai[role])
            table.insert(ai_actions, ai[role])
        end
    end
    for _, action in ipairs(extra_ai) do table.insert(ai_actions, action) end
    if #extra_ai > 0 then
        table.insert(ai_row, { text = _("More AI…"), callback = function() openActions(extra_ai) end })
    end
    if #ai_row > 0 and not fitActionRow(ai_row, inner_width, target) then
        ai_row = { { text = _("AI actions…"), callback = function() openActions(ai_actions) end } }
        fitActionRow(ai_row, inner_width, target)
    end

    local more = { text = _("More…"), callback = function() openActions(tools) end }
    if #tools > 0 then table.insert(primary, more) end
    if not fitActionRow(primary, inner_width, target) then
        if primary[#primary] == more then table.remove(primary) end
        for i = #primary, 3, -1 do table.insert(tools, 1, table.remove(primary, i)) end
        if #tools > 0 then table.insert(primary, more) end
    end
    local rows = {}
    if fitActionRow(primary, inner_width, target) then
        rows[1] = primary
    else
        local book = {}
        for _, action in ipairs(primary) do
            if action ~= more then table.insert(book, action) end
        end
        for _, action in ipairs(tools) do table.insert(book, action) end
        local row = { { text = _("Book actions…"), callback = function() openActions(book) end } }
        fitActionRow(row, inner_width, target)
        rows[1] = row
    end
    if #ai_row > 0 then rows[#rows + 1] = ai_row end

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
        onCloseWidget = function(closing_dialog)
            return closeMenuWidget(self, closing_dialog)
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
