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
local Font = require("ui/font")
local Geom = require("ui/geometry")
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

local function closeSubmenus(highlight, keep)
    local menus = highlight._highlight_submenus
    while menus and #menus > (keep or 0) do
        UIManager:close(table.remove(menus))
    end
end

local function closeMenuForAction(highlight)
    closeSubmenus(highlight)
    local dialog = highlight.highlight_dialog
    highlight.highlight_dialog = nil
    if dialog then UIManager:close(dialog) end
end

local function closeMenuWidget(highlight, dialog)
    if highlight.highlight_dialog == dialog then
        closeSubmenus(highlight)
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

local function measureAction(action, target)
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
    return math.max(target, label_w + 2 * padding),
        math.max(label_h, target - 2 * Size.padding.buttontable)
end

-- ButtonTable takes explicit pixel widths and puts padding outside its height override.
local function fitActionRow(actions, width, target)
    local available = width - Size.line.medium * (#actions - 1)
    local widths, total = {}, 0
    for i, action in ipairs(actions) do
        widths[i], action.height = measureAction(action, target)
        total = total + widths[i]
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

-- Sizes compensate for the different amounts of whitespace in the existing SVGs.
local ICON_ACTIONS = {
    { "05_dict", "hl.dict", 36 },
    { "03_translate", "hl.translate", 34 },
    { "02_highlight", "hl.lighten", 40 },
    { "04_note", "hl.note", 40 },
    { "06_search", "hl.search", 47 },
    { "80_copy", "hl.copy", 42 },
}

local function newHighlightDialog(rows, width)
    return ButtonDialog:new{
        width = width,
        buttons = rows,
        onShow = function(shown)
            UIManager:setDirty(shown, function()
                return "[ui]", shown:getContentSize()
            end)
        end,
    }
end

local function showHighlightDialog(highlight, index, rows, width)
    local dialog = newHighlightDialog(rows, width)
    dialog.movable.anchor = function() return highlight:_getHighlightAnchor(dialog, index) end
    dialog.onCloseWidget = function(closing) return closeMenuWidget(highlight, closing) end
    highlight.highlight_dialog = dialog
    UIManager:show(dialog)
end

local function attachAt(dialog, position)
    -- Matching the popup width keeps this screen position in both layout directions.
    dialog.movable.anchor = function() return position, true end
    -- Keep it attached to the trigger while allowing its own buttons to receive taps.
    dialog.movable.ges_events = {}
    dialog.movable.key_events = {}
end

local function showSubmenu(highlight, dialog, position)
    local menus = highlight._highlight_submenus or {}
    highlight._highlight_submenus = menus
    table.insert(menus, dialog)
    attachAt(dialog, position)
    function dialog:onCloseWidget()
        for i = #menus, 1, -1 do
            if menus[i] == self then
                closeSubmenus(highlight, i)
                table.remove(menus)
                break
            end
        end
        return ButtonDialog.onCloseWidget(self)
    end
    UIManager:show(dialog)
end

function ReaderHighlight:onShowHighlightMenu(index)
    if not self.selected_text then return end
    closeMenuForAction(self)

    local target = action_layout.target()
    local frame = 2 * (Size.border.window + Size.padding.button)
    local max_inner = math.floor(Screen:getWidth() * 0.94) - frame
    local primary, tools, ai, extra_ai, controls = {}, {}, {}, {}, {}
    local mirrored = Bidi.mirroredUILayout()
    local forward = mirrored and " ←" or " →"
    local ai_labels = { definition = _("AI Definition"), explain = _("Explain"), ask = _("Ask AI…") .. forward }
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
                else
                    controls[id] = button
                end
            end
        end
    end

    for _, action in ipairs(ICON_ACTIONS) do
        local id, icon, size = unpack(action)
        local button = controls[id]
        if button then
            button.text = nil
            button.icon = icon
            button.icon_width = Screen:scaleBySize(size)
            button.icon_height = button.icon_width
            table.insert(primary, button)
            controls[id] = nil
        end
    end
    for _, button in ffiUtil.orderedPairs(controls) do table.insert(tools, button) end

    local function openActions(actions, parent, id)
        local trigger = parent:getButtonById(id).dimen:copy()
        local inner, row_height = target, 0
        local rows = {}
        for _, spec in ipairs(actions) do
            local item = {}
            for key, value in pairs(spec) do item[key] = value end
            item.align = "left"
            if not item.opens_submenu then
                item.callback = function()
                    closeSubmenus(self)
                    spec.callback()
                end
            end
            local width, height = measureAction(item, target)
            inner = math.max(inner, width)
            row_height = math.max(row_height, height)
            rows[#rows + 1] = { item }
        end
        inner = math.min(max_inner, inner)
        local function setRowWidths()
            for _, row in ipairs(rows) do
                row[1].width, row[1].height = inner, row_height
            end
        end
        setRowWidths()

        local function place(items, width)
            local dialog = newHighlightDialog(items, (width or inner) + frame)
            local position, blocked, connected, selection = self:_getSubmenuAnchor(
                index, dialog.movable[1]:getSize(), trigger)
            return dialog, position, blocked, connected, selection
        end
        local dialog, position, blocked, connected, selection = place(rows)
        if (blocked > 0 or selection > 0 or not connected) and #rows >= 2 and #rows <= 4 then
            -- A clipped vertical space can fit the same commands in two columns.
            local widths = { 0, 0 }
            for i, row in ipairs(rows) do
                local column = (i - 1) % 2 + 1
                widths[column] = math.max(widths[column], measureAction(row[1], target))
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
                local alternate, anchor, overlap, attached, selected = place(grid, width)
                if attached and overlap <= blocked and selected <= selection then
                    dialog:free()
                    showSubmenu(self, alternate, anchor)
                    return
                end
                alternate:free()
            end
        end
        if (blocked == 0 and connected and not dialog.cropping_widget) or #rows <= 2 then
            showSubmenu(self, dialog, position)
            return
        end
        dialog:free()

        -- Keep the parent visible even when the enabled actions exceed the free space.
        local page_size = math.max(1, math.min(#rows - 1, math.floor(Screen:getHeight() / target) - 1))
        local function pageRows(first, count, previous, following)
            local page = {}
            for i = first, math.min(first + count - 1, #rows) do
                page[#page + 1] = rows[i]
            end
            local controls = {
                { text = mirrored and "›" or "‹", font_size = 18, enabled = previous ~= nil, callback = previous },
                { text = mirrored and "‹" or "›", font_size = 18, enabled = following ~= nil, callback = following },
            }
            fitActionRow(controls, inner, target)
            page[#page + 1] = controls
            return page
        end
        inner = math.max(2 * target + Size.line.medium, inner)
        setRowWidths()
        while page_size > 1 do
            local probe, _, overlap, attached = place(pageRows(1, page_size))
            local fits = overlap == 0 and attached and not probe.cropping_widget
            probe:free()
            if fits then break end
            page_size = page_size - 1
        end
        local function showPage(first)
            local function changePage(next_first)
                return function()
                    closeSubmenus(self, #self._highlight_submenus - 1)
                    showPage(next_first)
                end
            end
            local items = pageRows(first, page_size,
                first > 1 and changePage(first - page_size) or nil,
                first + page_size <= #rows and changePage(first + page_size) or nil)
            local page, anchor = place(items)
            showSubmenu(self, page, anchor)
        end
        showPage(1)
    end

    if #tools > 0 then
        table.insert(primary, {
            id = "highlight_more", text = _("More…"), font_size = 18, font_bold = false,
            callback = function() openActions(tools, self.highlight_dialog, "highlight_more") end,
        })
    end
    local ai_actions = {}
    for _, role in ipairs({ "definition", "explain", "ask" }) do
        if ai[role] then table.insert(ai_actions, ai[role]) end
    end
    if #ai_actions > 0 or #extra_ai > 0 then
        local function openAI()
            local actions = #ai_actions == 0 and extra_ai or { unpack(ai_actions) }
            if #ai_actions > 0 and #extra_ai > 0 then
                table.insert(actions, {
                    id = "highlight_more_ai", text = _("More AI…"), font_size = 18, font_bold = false,
                    opens_submenu = true,
                    callback = function()
                        local menus = self._highlight_submenus
                        openActions(extra_ai, menus[#menus], "highlight_more_ai")
                    end,
                })
            end
            openActions(actions, self.highlight_dialog, "highlight_ai")
        end
        table.insert(primary, {
            id = "highlight_ai", text = _("AI…"), font_size = 18, font_bold = false, callback = openAI,
        })
    end

    if #primary == 0 then return end
    local cell_width, cell_height = 0, 0
    local separator = Size.line.medium
    for _, action in ipairs(primary) do
        local width, height = measureAction(action, target)
        cell_width = math.max(cell_width, width)
        cell_height = math.max(cell_height, height)
    end
    cell_width = math.min(cell_width, max_inner)
    local capacity = math.floor((max_inner + separator) / (cell_width + separator))
    local row_count = math.ceil(#primary / capacity)
    local columns = math.ceil(#primary / row_count)
    local rows = {}
    for i, action in ipairs(primary) do
        local row_index = math.floor((i - 1) / columns) + 1
        rows[row_index] = rows[row_index] or {}
        action.width, action.height = cell_width, cell_height
        table.insert(rows[row_index], action)
    end
    local inner = columns * (cell_width + separator) - separator
    showHighlightDialog(self, index, rows, inner + frame)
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

local function getSelectionBoxes(highlight, index, screen_w, screen_h)
    local selection = index and highlight.ui.annotation.annotations[index] or highlight.selected_text
    local boxes = {}
    if not selection then return boxes end
    local function collect(rectangles, page)
        for _, box in ipairs(rectangles or {}) do
            local rect = box
            if page then rect = highlight.view:pageToScreenTransform(page, box) end
            if rect and rect.w > 0 and rect.h > 0 and rect.x < screen_w and rect.y < screen_h
                    and rect.x + rect.w > 0 and rect.y + rect.h > 0 then
                table.insert(boxes, rect)
            end
        end
    end
    if highlight.ui.paging and selection.ext then
        for _, page in ipairs(highlight.view:getCurrentPageList()) do
            local part = selection.ext[page]
            if part then
                collect(highlight.document:getPageBoxesFromPositions(page, part.pos0, part.pos1), page)
            end
        end
    else
        local rectangles = index and highlight:getHighlightVisibleBoxes(index) or selection.sboxes or selection.pboxes
        collect(rectangles, highlight.ui.paging and selection.pos0.page or nil)
    end
    return boxes
end

local function overlapArea(x, y, box, rectangles)
    local area = 0
    for _, rect in ipairs(rectangles) do
        local w = math.min(rect.x + rect.w, x + box.w) - math.max(rect.x, x)
        local h = math.min(rect.y + rect.h, y + box.h) - math.max(rect.y, y)
        area = area + math.max(0, w) * math.max(0, h)
    end
    return area
end

function ReaderHighlight:_getHighlightAnchor(dialog, index)
    local screen_w, screen_h = Screen:getWidth(), Screen:getHeight()
    local position = G_reader_settings:readSetting("highlight_dialog_position", "gesture")
    local box = dialog:getContentSize()
    local padding = Size.padding.small
    local x_min, x_max = padding, screen_w - padding - box.w
    local y_min, y_max = padding, screen_h - padding - box.h
    local center = math.floor((screen_w - box.w) / 2)
    local function at(x, y)
        -- Supplying the menu width keeps MovableContainer's RTL alignment symmetric.
        return { x = x, y = y, w = box.w, h = 0 }, true
    end

    if position == "center" then return end
    if position == "top" then return at(center, y_min) end
    if position == "bottom" then return at(center, y_max) end

    local boxes = getSelectionBoxes(self, index, screen_w, screen_h)
    if #boxes == 0 then return end
    local bounds = Geom.boundingBox(boxes)
    local x = math.max(x_min, math.min(x_max, math.floor(bounds.x + (bounds.w - box.w) / 2)))
    local y = math.max(y_min, math.min(y_max, math.floor(bounds.y + (bounds.h - box.h) / 2)))
    local above, below = bounds.y - padding - box.h, bounds.y + bounds.h + padding
    if below <= y_max then return at(x, below) end
    if above >= y_min then return at(x, above) end

    -- A tall selection can leave usable room beside the text, especially in landscape.
    local left, right = bounds.x - padding - box.w, bounds.x + bounds.w + padding
    if left >= x_min and (right > x_max or x - left <= right - x) then return at(left, y) end
    if right <= x_max then return at(right, y) end

    if overlapArea(x, y_min, box, boxes) < overlapArea(x, y_max, box, boxes) then
        return at(x, y_min)
    end
    return at(x, y_max)
end

function action_layout.anchor(box, trigger, options)
    options = options or {}
    local viewport = options.viewport or { x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    local gap = Size.padding.small
    local parents, selection = options.parents or {}, options.selection or {}
    local parent = parents[#parents] or trigger
    local xmin, ymin = viewport.x + gap, viewport.y + gap
    local xmax = math.max(xmin, viewport.x + viewport.w - box.w - gap)
    local ymax = math.max(ymin, viewport.y + viewport.h - box.h - gap)
    local xc = math.floor(trigger.x + (trigger.w - box.w) / 2)
    local yc = math.floor(trigger.y + (trigger.h - box.h) / 2)
    local function clamp(value, lo, hi)
        return math.max(lo, math.min(hi, value))
    end
    local xs, ys, has_x, has_y = {}, {}, {}, {}
    local function addX(x)
        x = clamp(x, xmin, xmax)
        if has_x[x] then return end
        has_x[x], xs[#xs + 1] = true, x
    end
    local function addY(y)
        y = clamp(y, ymin, ymax)
        if has_y[y] then return end
        has_y[y], ys[#ys + 1] = true, y
    end

    -- The smallest overlap occurs at an edge or where the popup is centered on the trigger.
    addX(xc)
    addY(yc)
    addX(xmin)
    addX(xmax)
    addY(ymin)
    addY(ymax)
    local function addEdges(rect, padding)
        local right, bottom = rect.x + rect.w, rect.y + rect.h
        addX(rect.x - box.w - padding)
        addX(right + padding)
        addY(rect.y - box.h - padding)
        addY(bottom + padding)
        if padding == 0 then
            addX(rect.x)
            addX(right - box.w)
            addY(rect.y)
            addY(bottom - box.h)
        end
    end
    addEdges(trigger, gap)
    for _, rect in ipairs(parents) do addEdges(rect, gap) end
    for _, rect in ipairs(selection) do addEdges(rect, 0) end

    local trigger_gap = gap + Size.border.window + math.max(Size.padding.button, Size.span.vertical_default)
    local best, blocked, covered, detached, distance, side, alignment
    local trigger_rects = { trigger }
    local function consider(x, y)
        local b = overlapArea(x, y, box, parents) + overlapArea(x, y, box, trigger_rects)
        if blocked and b > blocked then return end
        local c = overlapArea(x, y, box, selection)
        local dx = math.max(trigger.x - x - box.w, x - trigger.x - trigger.w, 0)
        local dy = math.max(trigger.y - y - box.h, y - trigger.y - trigger.h, 0)
        local g = dx + dy
        local align = dy > 0 and math.abs(x - xc) or math.abs(y - yc)
        -- A nearby corner alone does not visually connect the menu to the button.
        local d = g <= trigger_gap and (dx == 0 and dy > 0 and align <= box.w / 2
            or dy == 0 and dx > 0 and align <= box.h / 2) and 0 or 1
        local lateral = dy == 0 and 1 or 0
        if not best or b < blocked or (b == blocked and (d < detached
                or (d == detached and (c < covered or (c == covered and (g < distance
                    or (g == distance and (lateral < side or (lateral == side and align < alignment))))))))) then
            best, blocked, covered, detached, distance, side, alignment =
                { x = x, y = y, w = box.w, h = 0 }, b, c, d, g, lateral, align
        end
    end
    local x, y = clamp(xc, xmin, xmax), clamp(yc, ymin, ymax)
    local above = clamp(parent.y - box.h - gap, ymin, ymax)
    local below = clamp(parent.y + parent.h + gap, ymin, ymax)
    consider(x, options.prefer_down and below or above)
    consider(x, options.prefer_down and above or below)
    consider(clamp(parent.x - box.w - gap, xmin, xmax), y)
    consider(clamp(parent.x + parent.w + gap, xmin, xmax), y)
    for _, cx in ipairs(xs) do
        for _, cy in ipairs(ys) do consider(cx, cy) end
    end
    if detached ~= 0 or covered > 0 then
        -- In tight spaces, allow the gap between frames to shrink to a pixel.
        for _, rect in ipairs(parents) do addEdges(rect, 1) end
        for _, cx in ipairs(xs) do
            for _, cy in ipairs(ys) do consider(cx, cy) end
        end
    end
    return best, blocked, detached == 0, covered
end

function action_layout.textSelection(widget)
    local rects = {}
    if widget and widget.dimen then
        for i, rect in ipairs(widget.highlight_rects or {}) do
            rects[i] = { x = widget.dimen.x + rect.x, y = widget.dimen.y + rect.y, w = rect.w, h = rect.h }
        end
    end
    return rects
end

function action_layout.attach(dialog, trigger, options)
    local position, blocked = action_layout.anchor(dialog.movable[1]:getSize(), trigger, options)
    attachAt(dialog, position)
    return position, blocked
end

function ReaderHighlight:_getSubmenuAnchor(index, box, trigger)
    local parents = { self.highlight_dialog:getContentSize() }
    for _, menu in ipairs(self._highlight_submenus or {}) do
        parents[#parents + 1] = menu:getContentSize()
    end
    return action_layout.anchor(box, trigger, {
        parents = parents,
        selection = getSelectionBoxes(self, index, Screen:getWidth(), Screen:getHeight()),
        prefer_down = true,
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
