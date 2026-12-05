local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Screen = Device.screen
local Size = require("ui/size")
local Geom = require("ui/geometry")
local Font = require("ui/font")
local TextWidget = require("ui/widget/textwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local Bidi = require("ui/bidi")
local Button = require("ui/widget/button")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")

local Layout = {}

local function labelPadding(action)
    return action.label_padding or (action.align == "left" and Size.padding.large or Size.padding.button)
end

function Layout.measure(action, target)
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
    return math.max(target, action.min_width or 0, label_w + 2 * labelPadding(action)),
        math.max(label_h, target - 2 * Size.padding.buttontable)
end

local function wrappedLabel(action, fgcolor)
    local face = Font:getFace(action.font_face or Button.text_font_face, action.font_size)
    local line_height = 0.2
    local alignment = action.align == "left" and (Bidi.mirroredUILayout() and "right" or "left") or "center"
    return TextBoxWidget:new{
        text = action.text,
        face = face,
        bold = action.font_bold,
        lang = action.lang,
        width = action.width - 2 * labelPadding(action),
        height = action.label_lines * math.floor((1 + line_height) * face.size + 0.5),
        height_adjust = true,
        height_overflow_show_ellipsis = true,
        line_height = line_height,
        alignment = alignment,
        alignment_strict = true,
        auto_para_direction = true,
        fgcolor = fgcolor,
    }
end

function Layout.wrapLabel(action, max_lines)
    action.label_lines = max_lines
    action.avoid_text_truncation = false
    local label = wrappedLabel(action)
    action.height = math.max(action.height, label:getSize().h)
    local overflow = label.line_with_ellipsis ~= nil
    label:free(true)
    return overflow
end

function Layout.installWrappedLabels(dialog)
    for i, row in ipairs(dialog.buttons) do
        for j, action in ipairs(row) do
            if action.label_lines then
                local button = dialog.buttontable.buttons_layout[i][j]
                local original = button.label_widget
                local label = wrappedLabel(action, original.fgcolor)
                -- ButtonTable has already reserved the measured label height.
                -- Keep the original frame, focus and gesture ranges.
                button.label_widget = label
                button.label_container[1] = label
                original:free(true)
            end
        end
    end
end

function Layout.compactTrigger(action)
    action.font_size = action.font_size or 16
    action.font_bold = false
    action.compact_trigger = true
    return action
end

local function usesCompactSlot(action)
    return action.icon or action.compact_trigger
end

function Layout.styleToolbar(row)
    for i = 1, #row - 1 do
        if usesCompactSlot(row[i]) or usesCompactSlot(row[i + 1]) then
            row[i].no_vertical_sep = true
        end
    end
end

-- ButtonTable takes explicit pixel widths and puts padding outside its height override.
function Layout.fit(actions, width)
    local target = Layout.target()
    local available = width - Size.line.medium * (#actions - 1)
    local widths, total, row_height, flexible = {}, 0, 0, 0
    for i, action in ipairs(actions) do
        widths[i], action.height = Layout.measure(action, target)
        total = total + widths[i]
        row_height = math.max(row_height, action.height)
        if not usesCompactSlot(action) then flexible = flexible + 1 end
    end
    if total > available then return end
    local remainder = available - total
    local shared = 0
    for i, action in ipairs(actions) do
        action.width, action.height = widths[i], row_height
        if not usesCompactSlot(action) then
            local next_share = math.floor((shared + 1) * remainder / flexible)
            action.width = action.width + next_share - math.floor(shared * remainder / flexible)
            shared = shared + 1
        end
    end
    Layout.styleToolbar(actions)
    return actions
end

function Layout.target(touch_mm)
    return math.ceil((touch_mm or 9.6) * (Device:getDeviceScreenDPI() or Screen:getDPI()) / 25.4)
end

function Layout.buttonHeight()
    return Layout.target() - 2 * Size.padding.buttontable
end

function Layout.fitTitleMenuTarget(titlebar)
    local button = titlebar.left_button
    local extra = Layout.target() - button.dimen.h
    if extra > 0 then
        -- TitleBar extends the hit area below the icon without moving its glyph.
        button.padding_bottom = button.padding_bottom + extra
        button:update()
    end
end

-- A group of one action keeps the action's own label, state and callback.
function Layout.actionOrMenu(actions, menu)
    if #actions <= 1 then return actions[1] end
    return menu
end

-- These assets share the stock Button icon box and the app bar's SVG canvas.
local selection_icons = {
    lookup_selection = "hl.dict",
    translate_selection = "hl.translate",
    save_book_highlight = "hl.lighten",
    book_note = "hl.note",
    search_selection = "hl.search",
    copy_selection = "hl.copy",
    highlight_ai = "hl.ai",
}

function Layout.selectionIcon(action, role)
    local icon = selection_icons[role or action.id]
    if not icon then return end
    local label = action.text
    action.text = nil
    action.icon = icon
    action.hold_callback = action.hold_callback or function()
        UIManager:show(Notification:new{ text = label })
    end
    return action
end

function Layout.iconRowSize(actions, available)
    local target = Layout.target()
    local width, height = target, 0
    for _, action in ipairs(actions) do
        local w, h = Layout.measure(action, target)
        width = math.max(width, w)
        height = math.max(height, h)
    end
    local separator = Size.line.medium
    local capacity = math.max(1, math.floor((available + separator) / (width + separator)))
    local columns = #actions > capacity and math.ceil(#actions / math.ceil(#actions / capacity)) or #actions
    return math.max(target, columns * (width + separator) - separator), height, columns
end

local function columnWidth(width, columns, column)
    local available = width - (columns - 1) * Size.line.medium
    return math.floor(column * available / columns) - math.floor((column - 1) * available / columns)
end

function Layout.iconRows(actions, width, height, columns, fill_last_row)
    local rows = {}
    for i, action in ipairs(actions) do
        local row_index = math.floor((i - 1) / columns) + 1
        local row_start = (row_index - 1) * columns
        local row_columns = fill_last_row and math.min(columns, #actions - row_start) or columns
        rows[row_index] = rows[row_index] or {}
        action.width = columnWidth(width, row_columns, i - row_start)
        action.height = height
        table.insert(rows[row_index], action)
    end
    for _, row in ipairs(rows) do Layout.styleToolbar(row) end
    return rows
end

-- Keep the compact cells at their measured width and wrap long toolbars by action.
function Layout.toolbarRows(actions, width)
    local rows, row, used = {}, {}, 0
    local target = Layout.target()
    local separator = Size.line.medium
    for _, action in ipairs(actions) do
        local minimum = Layout.measure(action, target)
        if #row > 0 and used + separator + minimum > width then
            Layout.fit(row, width)
            rows[#rows + 1] = row
            row, used = {}, 0
        end
        used = used + (#row > 0 and separator or 0) + minimum
        row[#row + 1] = action
    end
    if #row > 0 then
        Layout.fit(row, width)
        rows[#rows + 1] = row
    end
    return rows
end

function Layout.selectionRows(icons, labels, max_width, on_label_overflow)
    local target = Layout.target()
    local frame = 2 * (Size.border.window + Size.padding.button)
    local available = max_width - frame
    local inner, icon_height, columns = Layout.iconRowSize(icons, available)
    local widths, multiline, label_rows = {}, {}, {}
    for i, action in ipairs(labels) do
        action.font_size = action.font_size or 16
        action.font_bold = action.font_bold == true
        action.label_padding = action.label_padding or Size.padding.default
        widths[i], action.height = Layout.measure(action, target)
        multiline[i] = not action.icon and action.text and action.text:find("\n", 1, true)
    end
    local i = 1
    while i <= #labels do
        local row, width = { labels[i] }, widths[i]
        if widths[i + 1] and not multiline[i] and not multiline[i + 1] then
            local pair_width = 2 * math.max(width, widths[i + 1]) + Size.line.medium
            if pair_width <= available then
                row[2], width = labels[i + 1], pair_width
            end
        end
        label_rows[#label_rows + 1] = row
        inner = math.max(inner, math.min(available, width))
        i = i + #row
    end
    local rows = Layout.iconRows(icons, inner, icon_height, columns, true)
    i = 1
    for _, row in ipairs(label_rows) do
        local height = 0
        for column, action in ipairs(row) do
            action.width = columnWidth(inner, #row, column)
            if not action.icon and (widths[i] > action.width or multiline[i]) then
                if Layout.wrapLabel(action, 3) and on_label_overflow then
                    on_label_overflow(action)
                end
            end
            i = i + 1
            height = math.max(height, action.height)
        end
        for _, action in ipairs(row) do action.height = height end
        rows[#rows + 1] = row
    end
    return rows, inner + frame
end

function Layout.selectionMenu(actions, width)
    local by_id = {}
    for _, action in ipairs(actions) do
        if selection_icons[action.id] then by_id[action.id] = action end
    end
    local icons, labels = {}, {}
    for _, id in ipairs({ "lookup_selection", "translate_selection", "save_book_highlight",
        "book_note", "search_selection", "copy_selection" }) do
        local action = by_id[id]
        if action then icons[#icons + 1] = Layout.selectionIcon(action) end
    end
    for _, action in ipairs(actions) do
        if not action.icon then
            if action.id == "save_definition" then action.font_bold = true end
            labels[#labels + 1] = action
        end
    end
    return Layout.selectionRows(icons, labels, width)
end

-- Menus use screen-space anchors and hit regions. A changed viewport invalidates both.
function Layout.dismissOnViewportChange(dialog)
    local width, height = Screen:getWidth(), Screen:getHeight()
    local rotation = Screen:getRotationMode()
    local function dismiss()
        if UIManager:isWidgetShown(dialog) and (width ~= Screen:getWidth()
                or height ~= Screen:getHeight() or rotation ~= Screen:getRotationMode()) then
            UIManager:close(dialog)
        end
    end
    local function watch(event)
        local handler = dialog[event]
        dialog[event] = function(self, ...)
            UIManager:unschedule(dismiss)
            UIManager:nextTick(dismiss)
            if handler then return handler(self, ...) end
        end
    end
    watch("onSetRotationMode")
    watch("onScreenResize")
end

local function useOpaqueBackdrop(dialog)
    -- A viewport with no clear placement can show the menu on its own surface.
    local paint, show, close = dialog.paintTo, dialog.onShow, dialog.onCloseWidget
    dialog.covers_fullscreen = true
    function dialog:paintTo(bb, x, y)
        bb:fill(Blitbuffer.COLOR_WHITE)
        paint(self, bb, x, y)
    end
    function dialog:onShow()
        if show then show(self) end
        UIManager:setDirty(self, "ui")
    end
    function dialog:onCloseWidget()
        if close then close(self) end
        UIManager:setDirty(nil, "ui")
    end
    if UIManager:isWidgetShown(dialog) then UIManager:setDirty(dialog, "ui") end
end

function Layout.attachAt(dialog, position, use_backdrop)
    if use_backdrop then useOpaqueBackdrop(dialog) end
    -- Matching the popup width keeps this screen position in both layout directions.
    dialog.movable.anchor = function() return position, true end
    -- Keep it attached to the trigger while allowing its own buttons to receive taps.
    dialog.movable.ges_events = {}
    dialog.movable.key_events = {}
    Layout.dismissOnViewportChange(dialog)
end

function Layout.overlapArea(x, y, box, rectangles)
    local area = 0
    for _, rect in ipairs(rectangles) do
        local w = math.min(rect.x + rect.w, x + box.w) - math.max(rect.x, x)
        local h = math.min(rect.y + rect.h, y + box.h) - math.max(rect.y, y)
        area = area + math.max(0, w) * math.max(0, h)
    end
    return area
end

function Layout.selectionAnchor(box, boxes, position)
    local screen_w, screen_h = Screen:getWidth(), Screen:getHeight()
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

    if Layout.overlapArea(x, y_min, box, boxes) < Layout.overlapArea(x, y_max, box, boxes) then
        return at(x, y_min)
    end
    return at(x, y_max)
end

function Layout.frameClearance()
    return Size.border.window + math.max(Size.padding.button, Screen:scaleBySize(3))
end

local function frameBands(frames)
    local bands = {}
    local gap = Layout.frameClearance()
    for _, frame in ipairs(frames) do
        local x, y = frame.x - gap, frame.y - gap
        local w, h = frame.w + 2 * gap, frame.h + 2 * gap
        local thickness = 2 * gap
        bands[#bands + 1] = { x = x, y = y, w = w, h = thickness }
        bands[#bands + 1] = { x = x, y = y + h - thickness, w = w, h = thickness }
        bands[#bands + 1] = { x = x, y = y, w = thickness, h = h }
        bands[#bands + 1] = { x = x + w - thickness, y = y, w = thickness, h = h }
    end
    return bands
end

function Layout.anchor(box, trigger, options)
    options = options or {}
    local viewport = options.viewport or { x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    local gap = Size.padding.small
    local parents, selection = options.parents or {}, options.selection or {}
    local protected = options.protected or {}
    local borders = frameBands(options.frames or {})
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
    for _, rect in ipairs(protected) do addEdges(rect, gap) end
    for _, rect in ipairs(borders) do addEdges(rect, 0) end

    local trigger_gap = gap + Size.border.window + math.max(Size.padding.button, Size.span.vertical_default)
    if #borders > 0 then trigger_gap = trigger_gap + Layout.frameClearance() end
    local best, frame_overlap, obscured, blocked, covered, detached, preference, distance, side, alignment
    local trigger_rects = { trigger }
    local function improves(f, p, b, d, c, preferred, g, lateral, align)
        if not best then return true end
        if f ~= frame_overlap then return f < frame_overlap end
        if p ~= obscured then return p < obscured end
        if b ~= blocked then return b < blocked end
        if options.keep_selection_visible and c ~= covered then return c < covered end
        if d ~= detached then return d < detached end
        if c ~= covered then return c < covered end
        if preferred ~= preference then return preferred < preference end
        if g ~= distance then return g < distance end
        if lateral ~= side then return lateral < side end
        return align < alignment
    end
    local function consider(x, y)
        local f = Layout.overlapArea(x, y, box, borders)
        if frame_overlap and f > frame_overlap then return end
        local p = Layout.overlapArea(x, y, box, protected)
        if f == frame_overlap and p > obscured then return end
        local b = Layout.overlapArea(x, y, box, parents) + Layout.overlapArea(x, y, box, trigger_rects)
        if f == frame_overlap and p == obscured and b > blocked then return end
        local c = Layout.overlapArea(x, y, box, selection)
        local dx = math.max(trigger.x - x - box.w, x - trigger.x - trigger.w, 0)
        local dy = math.max(trigger.y - y - box.h, y - trigger.y - trigger.h, 0)
        local g = dx + dy
        local align = dy > 0 and math.abs(x - xc) or math.abs(y - yc)
        -- A nearby corner alone does not visually connect the menu to the button.
        local d = g <= trigger_gap and (dx == 0 and dy > 0 and align <= box.w / 2
            or dy == 0 and dx > 0 and align <= box.h / 2) and 0 or 1
        local lateral = dy == 0 and 1 or 0
        local preferred = 0
        if d == 0 and options.prefer_down ~= nil then
            local below = y >= trigger.y + trigger.h
            preferred = dy > 0 and below == options.prefer_down and 0 or 1
        end
        if improves(f, p, b, d, c, preferred, g, lateral, align) then
            best, frame_overlap, obscured, blocked, covered, detached, preference, distance, side, alignment =
                { x = x, y = y, w = box.w, h = 0 }, f, p, b, c, d, preferred, g, lateral, align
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
    if detached ~= 0 or covered > 0 or obscured > 0 or frame_overlap > 0 then
        -- Try tighter positions around the controls while preserving frame clearance.
        for _, rect in ipairs(parents) do addEdges(rect, 1) end
        for _, rect in ipairs(protected) do addEdges(rect, 0) end
        for _, cx in ipairs(xs) do
            for _, cy in ipairs(ys) do consider(cx, cy) end
        end
    end
    return best, blocked + frame_overlap, detached == 0, covered, frame_overlap > 0
end

function Layout.textSelection(widget)
    local rects = {}
    if widget and widget.dimen then
        for i, rect in ipairs(widget.highlight_rects or {}) do
            rects[i] = { x = widget.dimen.x + rect.x, y = widget.dimen.y + rect.y, w = rect.w, h = rect.h }
        end
    end
    return rects
end

local function ownerFrame(owner)
    return owner and (owner.frame or owner.dict_frame or owner.dialog_frame
        or (owner.movable and owner.movable[1]) or (owner.title_bar and owner[1]))
end

function Layout.attach(dialog, trigger, options, owner)
    local frame = ownerFrame(owner)
    if frame and frame.dimen then
        local placement = {}
        for key, value in pairs(options or {}) do placement[key] = value end
        placement.frames = { frame.dimen }
        for _, ancestor in ipairs(options and options.frames or {}) do
            placement.frames[#placement.frames + 1] = ancestor
        end
        options = placement
    end
    local position, blocked, _, _, use_backdrop = Layout.anchor(dialog.movable[1]:getSize(), trigger, options)
    Layout.attachAt(dialog, position, use_backdrop)
    return position, blocked
end

function Layout.attachTitleMenu(dialog, titlebar, owner, selection, options)
    -- Stock TextViewer, Page Browser and Book Map align to the glyph, not the hit area.
    local icon = titlebar.left_button.image.dimen
    local owner_frame = ownerFrame(owner)
    local frame = owner_frame and owner_frame.dimen
    if not (icon and frame and titlebar.dimen) then return end
    local bottom = options and options.viewport_bottom or Screen:getHeight()
    local box = dialog.movable[1]:getSize()
    local clearance = Layout.frameClearance()
    local left = frame.x + clearance
    local right = frame.x + frame.w - clearance
    if box.w > right - left then
        left, right = clearance, Screen:getWidth() - clearance
    end
    local x = Bidi.mirroredUILayout() and icon.x + icon.w - box.w or icon.x
    x = math.max(left, math.min(right - box.w, x))
    local gap = Size.padding.small
    local title = titlebar.dimen
    local trigger = options and titlebar.left_button.dimen or icon
    local function attachIfVisible(y)
        local crosses_frame = y < frame.y + frame.h and y + box.h >= frame.y + frame.h
        local margin = options and crosses_frame and gap or 0
        if y - margin < clearance or y + box.h + margin > bottom - clearance then return end
        -- A white margin separates the two outlines where the popup crosses a short viewer.
        dialog.movable[1].margin = margin
        Layout.attachAt(dialog, { x = x - margin, y = y - margin, w = box.w + 2 * margin, h = 0 })
        return true
    end
    local below = math.max(title.y + title.h, trigger.y + trigger.h) + gap
    if attachIfVisible(below) then return end
    local above = math.min(frame.y, title.y, trigger.y) - Size.margin.default - box.h
    if attachIfVisible(above) then return end
    Layout.attach(dialog, trigger, {
        parents = { title, trigger },
        selection = selection,
        keep_selection_visible = selection ~= nil,
        prefer_down = true,
        viewport = { x = left - clearance, y = 0, w = right - left + 2 * clearance, h = bottom },
    }, owner)
end

package.loaded.kindle_action_layout = Layout
