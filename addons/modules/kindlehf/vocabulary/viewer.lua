local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local BD = require("ui/bidi")
local Font = require("ui/font")
local Size = require("ui/size")
local Geom = require("ui/geometry")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local VerticalSpan = require("ui/widget/verticalspan")
local TextViewer = require("ui/widget/textviewer")

local modules = require("datastorage"):getDataDir() .. "/patches/kindlehf/vocabulary/"
local Layout = dofile(modules .. "viewer-layout.lua")
local Definition = dofile(modules .. "definition.lua")
local Scroll = dofile(modules .. "comparison-scroll.lua")
local Comparison = dofile(modules .. "comparison.lua")
local Quote = dofile(modules .. "card-quote.lua")
local CardView = TextViewer:extend{ frame_refresh_mode = "ui" }
CardView.buildHeader = dofile(modules .. "card-header.lua")

function CardView:onShow()
    UIManager:setDirty(self, function() return self.frame_refresh_mode, self.frame.dimen end)
    return true
end

function CardView:onCloseWidget()
    UIManager:setDirty(nil, function() return self.frame_refresh_mode, self.frame.dimen end)
end

function CardView:onSwipe(arg, ges)
    local frame = self.new_definition_frame
    if frame and ges.pos:intersectWith(frame.dimen) then
        local direction = BD.flipDirectionIfMirroredUILayout(ges.direction)
        if direction == "west" or direction == "east" then
            self.new_definition_scroll:scrollText(direction == "west" and 1 or -1)
            return true
        end
        UIManager:setDirty(nil, "full")
        return false
    end
    return TextViewer.onSwipe(self, arg, ges)
end

function CardView:onForwardingTouch(arg, ges)
    local frame = self.new_definition_frame
    if frame and ges.pos:intersectWith(frame.dimen) then
        self.movable._touch_pre_pan_was_inside = false
        return
    end
    return TextViewer.onForwardingTouch(self, arg, ges)
end

function CardView:onForwardingPanRelease(arg, ges)
    local frame = self.new_definition_frame
    local delta = ges.from_mousewheel and ges.relative and ges.relative.y
    if frame and delta and ges.pos and ges.pos:intersectWith(frame.dimen) then
        if delta ~= 0 then self.new_definition_scroll:scrollText(delta < 0 and 1 or -1) end
        return true
    end
    return TextViewer.onForwardingPanRelease(self, arg, ges)
end

function CardView:handleTextSelection(text, duration, first, last, sourceIndex)
    local copy_end = self.definition_copy_end
    if copy_end and sourceIndex and sourceIndex(last) > copy_end then
        local copy_start = first > 1 and sourceIndex(first - 1) or 0
        if copy_start >= copy_end then return end
        text = text:sub(1, copy_end - copy_start)
        local _, characters = text:gsub("[^\128-\191]", "")
        last = first + characters - 1
    end
    TextViewer.handleTextSelection(self, text, duration, first, last, sourceIndex)
end

function CardView:reinit()
    if not self.comparison then return TextViewer.reinit(self) end
    local settings = G_reader_settings:readSetting("textviewer_text_types", {})
    settings[self.text_type] = {
        monospace_font = self.monospace_font, font_size = self.text_font_size, justified = self.justified,
    }
    self:init(true)
    UIManager:setDirty("all", function() return "partial", self.frame.dimen end)
end

local function measureBody(self, header, schedule_row, inset, reinit)
    local dock = ButtonTable:new{
        width = self.width - 2 * self.button_padding, buttons = self.buttons_table, zero_sep = true,
    }
    local dock_height = dock:getSize().h
    dock:free()
    local available = self.max_frame_height - 2 * Size.border.window - header:getSize().h - dock_height
        - (schedule_row and schedule_row:getSize().h or 0)
    local settings = G_reader_settings:readSetting("textviewer_text_types", {})
    local lookup = settings[self.text_type] or self.text_types[self.text_type]
    local face = Font:getFace(lookup.monospace_font and "smallinfont" or "x_smallinfofont",
        self.text_font_size or lookup.font_size)
    local definition_source = not self.comparison and Definition.source(self.item)
    self.text, self.definition_copy_end = Definition.text(self.item, self.show_full_word, false, definition_source)
    local desired_definition, min_definition, glyph_overflow = Definition.height(self.text, self.width, inset, face)
    if self.fixed_preview then
        available = available - glyph_overflow
    end
    local body = { caption = definition_source, dock_height = dock_height }
    if self.comparison then
        body.pair = Comparison.measure(self, reinit, {
            inset = inset, face = face, available = available,
            desired = desired_definition, overflow = glyph_overflow,
        }, Definition, Layout)
        available = body.pair.saved_height
    elseif self.quote then
        body.source, body.quote, body.action = Quote.build(self, inset, available, desired_definition,
            min_definition, Layout)
        available = available - body.source:getSize().h - Size.padding.default
    end
    body.height = math.min(desired_definition, available)
    return body
end

local function mountBody(self, header, schedule_row, inset, body)
    local padding = Size.padding.default
    local source = body.source
    Definition.attachSource(self.scroll_text_w, body.caption)
    local native_titlebar = self.titlebar
    local group = self.frame[1]
    self.titlebar = header
    group[1] = header
    if self.comparison then
        Comparison.attach(self, group, inset, body.pair, Scroll)
    elseif source then
        local dock_index = #group
        table.insert(group, dock_index, CenterContainer:new{
            dimen = Geom:new{ w = self.width, h = source:getSize().h }, source,
        })
        table.insert(group, dock_index + 1, VerticalSpan:new{ width = padding })
    end
    if self.fixed_preview then
        group:resetLayout()
        local remaining = self.max_frame_height - self.frame:getSize().h
            - (schedule_row and schedule_row:getSize().h or 0)
        if remaining > 0 then table.insert(group, #group, VerticalSpan:new{ width = remaining }) end
    end
    if schedule_row then table.insert(group, #group, schedule_row) end
    local layout = self.button_table.layout
    if layout then
        if layout[1] and layout[1][1] == native_titlebar.left_button then
            layout[1][1] = header.left_button
        end
        if body.action then table.insert(layout, 2, { body.action }) end
        if self.previous_card then
            table.insert(layout, 2, { self.previous_card, self.next_card })
        end
    end
    native_titlebar:free()
    group:resetLayout()
    self.source_quote = body.quote
    self.source_action = body.action
end

function CardView:init(reinit)
    local inset = self.text_padding + self.text_margin
    local header, schedule_row = self:buildHeader(inset)
    local body = measureBody(self, header, schedule_row, inset, reinit)
    -- TextViewer sizes its scroll viewport using its own title bar's height.
    self.height = self.title_height + body.dock_height + body.height
    local previous_frame = reinit and self.frame.dimen
    if reinit then self.frame:free() end
    TextViewer.init(self, reinit)
    mountBody(self, header, schedule_row, inset, body)
    local offset = Layout.offset(self.frame:getSize(), Screen:getWidth(), Screen:getHeight(),
        self.owner_frame, self.fixed_top, self.center_in_owner, self.comparison_margin)
    self.movable:setMovedOffset(Geom:new(offset))
    if previous_frame then UIManager:setDirty("all", self.frame_refresh_mode, previous_frame) end
end

return {
    Card = CardView,
    quoteArrow = Quote.arrow,
    linkedQuote = Quote.link,
    definitionSource = Definition.source,
    definitionText = Definition.text,
    attachDefinitionSource = Definition.attachSource,
}
