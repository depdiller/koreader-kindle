local ReaderHighlight = require("apps/reader/modules/readerhighlight")
local Bidi = require("ui/bidi")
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
local Geom = require("ui/geometry")
local DataStorage = require("datastorage")
local ButtonDialog = require("ui/widget/buttondialog")
local TextViewer = require("ui/widget/textviewer")
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")
local selection = DataStorage:getDataDir() .. "/patches/kindlehf/selection/"
local Actions = dofile(selection .. "actions.lua")
local Lifecycle = dofile(selection .. "lifecycle.lua")
local installSelectionRefresh = dofile(selection .. "refresh.lua")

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

local function closeMenuForAction(highlight)
    if highlight._closing_selection_menu then return true end
    local dialog = highlight.highlight_dialog
    if not dialog then return end
    -- Suppress onCloseWidget's clear while handing the selection to an action.
    highlight.highlight_dialog = nil
    local closing = {}
    highlight._closing_selection_menu = closing
    local ok, err = pcall(Windows.close, dialog)
    highlight._closing_selection_menu = nil
    if not ok then
        -- A child may have failed before UIManager removed the parent from the stack.
        highlight.highlight_dialog = Lifecycle.afterCloseFailure(
            highlight.highlight_dialog, dialog, UIManager:isWidgetShown(dialog))
        error(err, 0)
    end
    -- Only install a successor after the old stack has closed successfully.
    if closing.reopen then
        highlight:onShowHighlightMenu(closing.index)
        return true
    end
end

function ReaderHighlight:onClose(keep_highlight)
    if closeMenuForAction(self) then return end
    return orig_onClose(self, keep_highlight)
end

function ReaderHighlight:onHighlightSearch()
    if closeMenuForAction(self) then return end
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
    -- A tap back on the book cancels a finished hold whose action released its window.
    -- The native accidental-tap recovery still applies while a hold is in progress.
    if ges and self.hold_pos and self.released_hold_pos == self.hold_pos
            and not self.highlight_dialog and not self.clear_id and not self.select_mode
            and not self._current_indicator_pos then
        self:clear()
        return true
    end
    return orig_onTap(self, arg, ges)
end

function ReaderHighlight:init()
    orig_init(self)

    self._highlight_buttons["02_highlight"] = nil
    self._highlight_buttons["03_copy"] = nil
    self._highlight_buttons["04_add_note"] = nil
    self._highlight_buttons["05_wikipedia"] = nil
    self._highlight_buttons["06_dictionary"] = nil
    self._highlight_buttons["07_translate"] = nil
    self._highlight_buttons["12_search"] = nil

    self._highlight_buttons["02_highlight"] = function(this)
        return {
            id = "save_book_highlight",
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
            id = "lookup_book_selection",
            text = _("Dictionary"),
            callback = function()
                this:lookupDict(index)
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

installSelectionRefresh(ReaderHighlight, Layout.refresh)

local function newHighlightDialog(rows, width)
    local dialog = ButtonDialog:new{
        width = width,
        buttons = rows,
        getRefreshRegion = function(panel) return panel:getContentSize() end,
        onShow = function(shown)
            UIManager:setDirty(shown, function()
                return "[ui]", shown:getRefreshRegion()
            end)
        end,
        onCloseWidget = function(closing)
            UIManager:setDirty(nil, function()
                return "ui", closing:getRefreshRegion()
            end)
        end,
    }
    Layout.installWrappedLabels(dialog)
    return dialog
end

local function allowNewSelection(highlight, dialog)
    local onGesture = dialog.onGesture
    function dialog:onGesture(ges)
        if ges.ges == "hold" and self.dimen and ges.pos:notIntersectWith(self.dimen) then
            local panel = highlight.highlight_dialog
            if panel and (panel == self or ges.pos:notIntersectWith(panel:getContentSize())) then
                highlight:onClose()
                return highlight.ui:handleEvent(Event:new("Gesture", ges))
            end
        end
        return onGesture(self, ges)
    end
end

local function bindVisibleActions(dialog)
    for _, row in ipairs(dialog.buttons) do
        for _, button in ipairs(row) do
            local run = button.callback
            if run then
                button.callback = function(...)
                    if Windows.isActive(dialog) then return run(...) end
                end
            end
        end
    end
end

local function showHighlightDialog(highlight, index, dialog)
    local rows = dialog.buttons
    if #rows > 1 and dialog:getButtonById("highlight_ai") then
        local size = dialog.movable[1]:getSize()
        local anchor = highlight:_getHighlightAnchor(dialog, index, size)
        local y = anchor and anchor.y or math.floor((Screen:getHeight() - size.h) / 2)
        local below = Screen:getHeight() - y - size.h
        if below < 2 * Layout.target() + 2 * Size.padding.small and y > below then
            -- Keep the AI trigger on the outside edge when the submenu must open above.
            table.insert(rows, 1, table.remove(rows))
            local width = dialog.width
            dialog:free()
            dialog = newHighlightDialog(rows, width)
        end
    end
    dialog.movable.anchor = function() return highlight:_getHighlightAnchor(dialog, index) end
    if highlight.ui and highlight.ui.paging and highlight.document.is_pdf then Layout.refresh.menu(dialog) end
    local close = dialog.onCloseWidget
    function dialog:onCloseWidget()
        if highlight.highlight_dialog == self then
            highlight.highlight_dialog = nil
            highlight:clear()
        end
        close(self)
    end
    bindVisibleActions(dialog)
    highlight.highlight_dialog = dialog
    allowNewSelection(highlight, dialog)
    Layout.dismissOnViewportChange(dialog)
    local ok, err = pcall(Windows.show, nil, dialog)
    if not ok then
        if highlight.highlight_dialog == dialog and not UIManager:isWidgetShown(dialog) then
            highlight.highlight_dialog = nil
        end
        error(err, 0)
    end
end

local function showSubmenu(highlight, parent, dialog, position, use_backdrop)
    function dialog:onClose()
        if use_backdrop then
            Windows.close(self)
        else
            highlight:onClose()
        end
        return true
    end
    function dialog:onTapClose(arg, ges)
        if not ges.pos:intersectWith(self:getContentSize()) then
            if not use_backdrop and ges.pos:intersectWith(parent:getContentSize()) then
                Windows.close(self)
            else
                self:onClose()
            end
            return true
        end
    end
    bindVisibleActions(dialog)
    Layout.attachAt(dialog, position, use_backdrop)
    if not use_backdrop then allowNewSelection(highlight, dialog) end
    Windows.show(parent, dialog, "highlight_submenu")
end

local function showFullActionName(owner, text, run)
    local height = Layout.buttonHeight()
    local viewer
    viewer = TextViewer:new{
        title = _("Action"),
        width = Screen:getWidth() - 2 * (Layout.selectionSideMargin() + Size.border.window),
        text = text,
        justified = false,
        show_menu = false,
        buttons_table = { {
            {
                id = "close_full_action", text = _("Close"), height = height,
                callback = function() viewer:onClose() end,
            },
            { id = "run_full_action", text = _("Run"), height = height, callback = function()
                if Windows.isActive(viewer) then run() end
            end },
        } },
    }
    Layout.dismissOnViewportChange(viewer)
    Windows.show(owner, viewer, "highlight_submenu")
end

local function menuActions(highlight, index, labels)
    local factories = highlight._highlight_buttons
    local ids = Actions.candidates(factories, index)
    local function visible(id)
        local button = factories[id](highlight, index)
        if button and (not button.show_in_highlight_dialog_func or button.show_in_highlight_dialog_func()) then
            return button
        end
    end
    local icons, tools, ai = Actions.group(ids, visible, labels)
    local primary = {}
    for _, item in ipairs(icons) do
        primary[#primary + 1] = Layout.selectionIcon(item.button, item.role)
    end
    for _, group in ipairs({ primary, tools, ai }) do
        for _, button in ipairs(group) do
            button.font_size = button.font_size or 18
            button.font_bold = false
        end
    end
    return primary, tools, ai
end

function ReaderHighlight:onShowHighlightMenu(index)
    if not self.selected_text then return end
    local closing = self._closing_selection_menu
    if closing then
        closing.reopen, closing.index = true, index
        return
    end
    if closeMenuForAction(self) then return end

    if index then self.selected_link = nil end
    local target = Layout.target()
    local frame = 2 * (Size.border.window + Size.padding.button)
    local max_width = Screen:getWidth() - 2 * Layout.selectionSideMargin()
    local max_inner = max_width - frame
    local mirrored = Bidi.mirroredUILayout()
    local forward = mirrored and " ←" or " →"
    local ai_labels = { definition = _("Quick Define"), explain = _("Explain"), ask = _("Ask AI…") .. forward }
    local primary, tools, ai_actions = menuActions(self, index, ai_labels)

    local function runAI(callback)
        local panel = self.highlight_dialog
        Windows.closeChildren(panel)
        if self.highlight_dialog ~= panel or not Windows.isActive(panel) then return end
        local ok, err = pcall(callback)
        if self.highlight_dialog == panel then self:onClose() end
        if not ok then error(err, 0) end
    end

    local function openActions(actions, parent, id)
        local trigger = parent:getButtonById(id).dimen:copy()
        local inner, row_height = target, 0
        local rows = {}
        for _, spec in ipairs(actions) do
            local item = {}
            for key, value in pairs(spec) do item[key] = value end
            item.align = "left"
            item.callback = spec.callback
            local width, height = Layout.measure(item, target)
            item.width = width
            inner = math.max(inner, width)
            row_height = math.max(row_height, height)
            rows[#rows + 1] = { item }
        end
        inner = math.min(max_inner, inner)
        local has_wrapped_labels = false
        for _, row in ipairs(rows) do
            local item = row[1]
            local wrap = not item.icon and item.text and (item.width > inner or item.text:find("\n", 1, true))
            item.width, item.height = inner, row_height
            if wrap then
                has_wrapped_labels = true
                if Layout.wrapLabel(item, 3) then
                    local run = item.callback
                    item.callback = function()
                        showFullActionName(parent.highlight_submenu, item.text, run)
                    end
                end
            end
        end

        local function place(items, width)
            local dialog = newHighlightDialog(items, (width or inner) + frame)
            local position, blocked, connected, selection, use_backdrop = self:_getSubmenuAnchor(
                index, dialog.movable[1]:getSize(), trigger)
            return dialog, position, blocked, connected, selection, use_backdrop
        end
        local dialog, position, blocked, connected, selection, use_backdrop = place(rows)
        if selection > 0 and not has_wrapped_labels and #rows >= 3 and #rows <= 4 then
            local line, width = {}, Size.line.medium * (#rows - 1)
            for i, row in ipairs(rows) do
                local item = util.tableDeepCopy(row[1])
                item.align = "center"
                item.label_padding = math.ceil(target / 5)
                item.width = Layout.measure(item, target)
                width = width + item.width
                line[i] = item
            end
            if width <= max_inner then
                local alternate, anchor, overlap, attached, selected, alternate_backdrop = place({ line }, width)
                if attached and overlap == 0 and selected == 0 then
                    dialog:free()
                    showSubmenu(self, parent, alternate, anchor, alternate_backdrop)
                    return
                end
                alternate:free()
            end
        end
        if not has_wrapped_labels and (blocked > 0 or selection > 0 or not connected) and #rows >= 2 and #rows <= 4 then
            -- A clipped vertical space can fit the same commands in two columns.
            local widths = { 0, 0 }
            for i, row in ipairs(rows) do
                local column = (i - 1) % 2 + 1
                widths[column] = math.max(widths[column], Layout.measure(row[1], target))
            end
            local width = widths[1] + widths[2] + Size.line.medium
            if width <= max_inner then
                local grid = {}
                for i, row in ipairs(rows) do
                    local column = (i - 1) % 2 + 1
                    local item = util.tableDeepCopy(row[1])
                    item.width = i == #rows and column == 1 and width or widths[column]
                    local line = math.ceil(i / 2)
                    grid[line] = grid[line] or {}
                    grid[line][column] = item
                end
                local alternate, anchor, overlap, attached, selected, alternate_backdrop = place(grid, width)
                if attached and overlap <= blocked and selected <= selection then
                    dialog:free()
                    showSubmenu(self, parent, alternate, anchor, alternate_backdrop)
                    return
                end
                alternate:free()
            end
        end
        if (blocked == 0 and connected and selection == 0 and not dialog.cropping_widget)
                or #rows == 1 or (#rows == 2 and not has_wrapped_labels) then
            showSubmenu(self, parent, dialog, position, use_backdrop)
            return
        end
        dialog:free()

        -- Keep the parent visible even when the enabled actions exceed the free space.
        local page_size = math.max(1, math.min(#rows - 1, math.floor(Screen:getHeight() / target) - 1))
        local function pageRows(items, first, count, previous, following)
            local page = {}
            for i = first, math.min(first + count - 1, #items) do
                page[#page + 1] = util.tableDeepCopy(items[i])
            end
            local controls = {
                { icon = mirrored and "chevron.right" or "chevron.left", enabled = previous ~= nil, callback = previous },
                { icon = mirrored and "chevron.left" or "chevron.right", enabled = following ~= nil, callback = following },
            }
            Layout.fit(controls, inner)
            page[#page + 1] = controls
            return page
        end
        inner = math.max(2 * target + Size.line.medium, inner)
        for _, row in ipairs(rows) do row[1].width = inner end
        -- A later page may contain taller labels than the first one.
        local largest_rows = rows
        if has_wrapped_labels then
            largest_rows = { unpack(rows) }
            table.sort(largest_rows, function(a, b) return a[1].height > b[1].height end)
        end
        while page_size > 1 do
            local probe, _, overlap, attached, covered = place(pageRows(largest_rows, 1, page_size))
            local fits = overlap == 0 and attached and covered == 0 and not probe.cropping_widget
            probe:free()
            if fits then break end
            page_size = page_size - 1
        end
        local function showPage(first)
            local function changePage(next_first)
                return function()
                    Windows.close(parent.highlight_submenu)
                    showPage(next_first)
                end
            end
            local items = pageRows(rows, first, page_size,
                first > 1 and changePage(first - page_size) or nil,
                first + page_size <= #rows and changePage(first + page_size) or nil)
            local page, anchor, _, _, _, page_backdrop = place(items)
            showSubmenu(self, parent, page, anchor, page_backdrop)
        end
        showPage(1)
    end

    for _, action in ipairs(ai_actions) do
        local callback = action.callback
        action.callback = function() runAI(callback) end
    end
    local ai_button = Layout.actionOrMenu(ai_actions, Layout.compactTrigger{
        id = "highlight_ai", text = _("AI…"),
        font_size = #tools == 0 and 24 or 18,
        callback = function() openActions(ai_actions, self.highlight_dialog, "highlight_ai") end,
    })
    if ai_button then
        if #tools == 0 and ai_button.compact_trigger and ai_button.text == "AI…" then
            Layout.selectionIcon(ai_button)
        end
        local width = Layout.measure(ai_button, target)
        if #tools == 0 and ai_button.compact_trigger and width == target then
            primary[#primary + 1] = ai_button
        else
            tools[#tools + 1] = ai_button
        end
    end

    if #primary == 0 and #tools == 0 then return end
    local separator = Size.line.medium
    local inner, icon_height, columns = Layout.iconRowSize(primary, max_inner)
    if ai_button and #tools == 1 and tools[1] == ai_button and #primary > 0 and columns == #primary then
        local width, height = Layout.measure(ai_button, target)
        local icon_cell_width = (inner + separator) / columns - separator
        width = math.max(width, icon_cell_width)
        local toolbar_width = inner + separator + width
        if toolbar_width <= max_inner then
            local rows = Layout.iconRows(primary, inner, math.max(icon_height, height), columns)
            ai_button.width, ai_button.height = width, rows[1][1].height
            rows[1][#primary + 1] = ai_button
            Layout.styleToolbar(rows[1])
            showHighlightDialog(self, index, newHighlightDialog(rows, toolbar_width + frame))
            return
        end
    end
    local function buildDialog(width)
        -- Layout adds measurements and callback wrappers specific to this width.
        local copies = { {}, {} }
        for group, actions in ipairs{ primary, tools } do
            for i, action in ipairs(actions) do
                local copy = {}
                for key, value in pairs(action) do copy[key] = value end
                copies[group][i] = copy
            end
        end
        local rows, dialog_width = Layout.selectionRows(copies[1], copies[2], width, function(action)
            local run = action.callback
            action.callback = function() showFullActionName(self.highlight_dialog, action.text, run) end
        end)
        return newHighlightDialog(rows, dialog_width)
    end
    local dialog = buildDialog(max_width)
    if dialog.cropping_widget and dialog.movable[1]:getSize().w > max_width then
        -- ButtonDialog adds the scrollbar outside the button table's requested width.
        local scrollbar_width = dialog.cropping_widget:getScrollbarWidth()
        dialog:free()
        dialog = buildDialog(max_width - scrollbar_width)
    end
    showHighlightDialog(self, index, dialog)
end

function ReaderHighlight:saveBookNote(selection, extend_to_sentence)
    local previous = self.selected_text
    self.selected_text = selection or previous
    local ok, index = pcall(self.saveHighlightFormatted, self, extend_to_sentence, "none")
    self.selected_text = previous
    if not ok then error(index, 0) end
    return index
end

function ReaderHighlight:addNote(text)
    local index = self:saveBookNote(nil, true)
    if not index then return end
    if text then
        self:clear()
    end
    self:editNote(index, true, text)
end

local function getSelectionBoxes(highlight, index)
    local selection = highlight.selected_text
    if index then selection = highlight.ui.annotation.annotations[index] end
    local boxes = {}
    if not selection then return boxes end
    local function collect(rectangles, page)
        for _, box in ipairs(rectangles or {}) do
            local rect = box
            if page then rect = highlight.view:pageToScreenTransform(page, box) end
            if rect then
                local x = math.max(0, rect.x)
                local y = math.max(0, rect.y)
                local right = math.min(Screen:getWidth(), rect.x + rect.w)
                local bottom = math.min(Screen:getHeight(), rect.y + rect.h)
                if right > x and bottom > y then
                    boxes[#boxes + 1] = Geom:new{ x = x, y = y, w = right - x, h = bottom - y }
                end
            end
        end
    end
    if highlight.ui.paging then
        for _, page in ipairs(highlight.view:getCurrentPageList()) do
            local part = selection.ext and selection.ext[page]
            if part then
                collect(highlight.document:getPageBoxesFromPositions(page, part.pos0, part.pos1), page)
            elseif not selection.ext and selection.pos0 and page == selection.pos0.page then
                if index then
                    collect(highlight.document:getPageBoxesFromPositions(page, selection.pos0, selection.pos1), page)
                else
                    collect(selection.sboxes or selection.pboxes, page)
                end
            end
        end
    else
        collect(index and highlight:getHighlightVisibleBoxes(index) or selection.sboxes or selection.pboxes)
    end
    return boxes
end

function ReaderHighlight:lookupDict(index)
    if closeMenuForAction(self) then return end
    self:highlightFromHoldPos()
    if self.selected_text then
        local dictionary = self.ui.dictionary
        -- An explicit Dictionary action stays local even if word gestures use AI.
        local lookup = dictionary._koassistant_original_onLookupWord or dictionary.onLookupWord
        lookup(dictionary, util.cleanupSelectedText(self.selected_text.text), false,
            getSelectionBoxes(self, index), self)
    end
end

function ReaderHighlight:_getHighlightAnchor(dialog, index, size)
    local position = G_reader_settings:readSetting("highlight_dialog_position", "gesture")
    local boxes = getSelectionBoxes(self, index)
    if #boxes == 0 and self.hold_screen_pos then
        local pos = self.hold_screen_pos
        boxes[1] = Geom:new{ x = pos.x, y = pos.y, w = 1, h = 1 }
    end
    return Layout.selectionAnchor(size or dialog:getContentSize(), boxes, position)
end

function ReaderHighlight:_getSubmenuAnchor(index, box, trigger)
    local parents = {}
    local menu = self.highlight_dialog
    while menu do
        parents[#parents + 1] = menu:getContentSize()
        menu = menu.highlight_submenu
    end
    return Layout.anchor(box, trigger, {
        parents = parents,
        frames = parents,
        selection = getSelectionBoxes(self, index),
        prefer_down = true,
        side_margin = Layout.selectionSideMargin(),
    })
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
