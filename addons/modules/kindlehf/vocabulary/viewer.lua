local util = require("util")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local BD = require("ui/bidi")
local Font = require("ui/font")
local Size = require("ui/size")
local Geom = require("ui/geometry")
local RenderText = require("ui/rendertext")
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconButton = require("ui/widget/iconbutton")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local TitleBar = require("ui/widget/titlebar")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local TextWidget = require("ui/widget/textwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local TextViewer = require("ui/widget/textviewer")
local GestureRange = require("ui/gesturerange")
local _ = require("gettext")
local T = require("ffi/util").template
local Layout = require("kindle_action_layout")
local Quote = require("kindle_quote_style")

local subtitle_color = Blitbuffer.COLOR_GRAY_6
local list_info_face = Font:getFace("cfont", 14)
local touchTarget = Layout.target

local function nonempty(value)
    return value and value ~= "" and value or nil
end

local function definitionSource(item)
    local provider
    if item.definition_kind == "dictionary" then
        provider = _("Dictionary")
    elseif item.definition_kind == "ai" then
        provider = _("Dict AI")
    elseif item.definition_kind == "translate" then
        provider = _("Translate")
    elseif item.definition_kind == "ai_translation" then
        provider = _("AI translation")
    elseif item.definition_kind == "koassistant" then
        provider = "KOAssistant"
    else
        return nil
    end
    local word = item.definition_word
    if word then
        word = word:gsub("%s+", " "):match("^%s*(.-)%s*$")
        if word == item.word:gsub("%s+", " ") then word = nil end
    end
    word = nonempty(word)
    if word then
        word = TextBoxWidget.PTF_BOLD_START .. BD.auto(word) .. TextBoxWidget.PTF_BOLD_END
    end
    local label = word and T(_("Definition source: %1 · %2"), provider, word)
        or T(_("Definition source: %1"), provider)
    return TextBoxWidget.PTF_HEADER .. label
end

local function definitionText(item, show_word, bold_word, source)
    local body = source and item.note:gsub("%s+$", "") or item.note
    local prefix = show_word and (item.word .. "\n\n") or ""
    local copy_end = source and #(prefix .. body) or nil
    if bold_word then
        prefix = TextBoxWidget.PTF_HEADER .. TextBoxWidget.PTF_BOLD_START .. item.word
            .. TextBoxWidget.PTF_BOLD_END .. "\n\n"
    end
    -- Reserve a final row in the same viewport and leave the source out of selectable text.
    if source then body = body .. "\n\u{00A0}" end
    return prefix .. body, copy_end
end

local function attachDefinitionSource(scroller, source)
    if not source then return end
    local textbox = scroller.text_widget
    local line_height = textbox:getLineHeight()
    local font_size = math.min(14, textbox:getFontSizeToFitHeight(line_height))
    local caption = TextBoxWidget:new{
        text = source, width = textbox.width, height = line_height,
        face = font_size == 14 and list_info_face or Font:getFace("cfont", font_size),
        fgcolor = subtitle_color, height_adjust = true,
        height_overflow_show_ellipsis = true, auto_para_direction = true,
    }
    textbox.definition_source = caption
    local paint = textbox.paintTo
    function textbox:paintTo(bb, x, y)
        paint(self, bb, x, y)
        local row = self:getAllLineCount() - self.virtual_line_num
        if row >= 0 and row < self:getVisLineCount() then
            local offset = math.floor((line_height - caption:getSize().h) / 2)
            caption:paintTo(bb, x, y + row * line_height + offset)
        end
    end
    local free = textbox.free
    function textbox:free(full)
        if full ~= false then caption:free(full) end
        free(self, full)
    end
end

local function definitionHeight(text, width, inset, face)
    local long = #text > 2048
    local measure = TextBoxWidget:new{
        text = long and "Ag" or text, face = face,
        auto_para_direction = true, for_measurement_only = true,
        width = width - 2 * inset - ScrollTextWidget.scroll_bar_width - ScrollTextWidget.text_scroll_span,
    }
    local line_height = measure:getLineHeight()
    local glyph_overflow = measure.line_glyph_extra_height
    local height = long and math.huge or measure:getAllLineCount() * line_height + 2 * inset
    measure:free()
    return height, 2 * line_height + 2 * inset, glyph_overflow
end

local function comparisonHeading(text, inset, width)
    local label = TextWidget:new{
        text = text, face = list_info_face, bold = true, fgcolor = subtitle_color,
        max_width = width - 2 * inset,
    }
    return FrameContainer:new{
        padding = 0, bordersize = 0, padding_left = inset, padding_right = inset,
        padding_top = Size.padding.default,
        LeftContainer:new{
            dimen = Geom:new{ w = width - 2 * inset, h = label:getSize().h },
            label,
        },
    }
end

-- The non-ASCII characters in Unicode's White_Space property.
local comparison_spaces = {}
for space in ("\u{85}\u{A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}"
        .. "\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}"):gmatch(util.UTF8_CHAR_PATTERN) do
    comparison_spaces[space] = true
end

local function comparisonLineHasText(text)
    if text:find("[^%s\128-\255]") then return true end
    for char in text:gmatch(util.UTF8_CHAR_PATTERN) do
        if #char > 1 and not comparison_spaces[char] then return true end
    end
    return false
end

local function alignComparisonText(scroller)
    local textbox = scroller.text_widget
    local update = textbox._updateLayout
    local logical_top = textbox.virtual_line_num
    local painted_top = logical_top
    local scrolling
    scroller.comparison_position = 1

    local function firstVisibleTextLine(first)
        local last = math.min(first + textbox:getVisLineCount() - 1, textbox:getAllLineCount())
        -- Keep paragraph breaks inside the viewport. Only skip lines at its top.
        for i = first, last do
            local line = textbox.vertical_string_list[i]
            if line.end_offset and line.end_offset >= line.offset then
                local text = textbox.use_xtext and textbox._xtext:getText(line.offset, line.end_offset)
                    or textbox:_getLineText(line)
                if comparisonLineHasText(text) then return i end
            end
        end
        return first
    end
    function textbox:_updateLayout(...)
        if scrolling then
            logical_top = self.virtual_line_num
            painted_top = firstVisibleTextLine(logical_top)
            self.virtual_line_num = painted_top
        end
        return update(self, ...)
    end

    -- Native scrolling and the scrollbar use the original line numbers. Rendering
    -- and selection use the painted position so a blank line cannot shift page steps.
    local function useLogicalTop(method)
        local scroll = textbox[method]
        textbox[method] = function(self, ...)
            local before = logical_top
            scrolling = true
            self.virtual_line_num = logical_top
            scroll(self, ...)
            self.virtual_line_num = painted_top
            scrolling = false
            if logical_top ~= before then
                scroller.comparison_position = self.vertical_string_list[logical_top].offset
            end
        end
    end
    for _, method in ipairs{ "scrollUp", "scrollDown", "scrollLines", "scrollToTop", "scrollToBottom", "scrollToRatio" } do
        useLogicalTop(method)
    end
    function textbox:getVisibleHeightRatios()
        local count = self:getAllLineCount()
        if count == 0 then return 0, 1 end
        return (logical_top - 1) / count, (logical_top - 1 + self:getVisLineCount()) / count
    end
    function scroller:onScrollUp()
        if logical_top <= 1 then return end
        self:scrollText(-1)
        return true
    end
    function scroller:onScrollDown()
        if logical_top + textbox:getVisLineCount() > textbox:getAllLineCount() then return end
        self:scrollText(1)
        return true
    end
    painted_top = firstVisibleTextLine(logical_top)
    if painted_top ~= logical_top then
        textbox.virtual_line_num = painted_top
        textbox:_updateLayout()
    end
end

local function restoreComparisonPosition(scroller, position)
    if not position or position <= 1 then return end
    local box = scroller.text_widget
    if scroller.v_scroll_bar.enable then
        local lines = box.vertical_string_list
        local first, last = 1, #lines
        while first < last do
            local middle = math.floor((first + last + 1) / 2)
            if lines[middle].offset <= position then first = middle else last = middle - 1 end
        end
        box:scrollLines(first - 1)
        scroller:updateScrollBar()
    end
    -- Keep the original character even if the new wrapping or height changes the top line.
    scroller.comparison_position = position
end

local function tappableQuote(panel, action)
    if not action then return panel end
    local container = InputContainer:new{ dimen = panel:getSize():copy(), panel }
    container.ges_events.TapQuote = { GestureRange:new{ ges = "tap", range = container.dimen } }
    function container:onTapQuote()
        if not action.enabled then return end
        action.callback()
        return true
    end
    return container
end

local function quoteArrow(label, callback)
    local icon_size = Quote.face().size
    local button = Button:new{
        icon = BD.mirroredUILayout() and "chevron.left" or "chevron.right",
        icon_width = icon_size, icon_height = icon_size,
        width = icon_size + 2 * Size.padding.default, height = touchTarget(),
        padding_h = 0, padding_v = 0, bordersize = 0, radius = 0, margin = 0,
        background = Quote.background, callback = callback,
    }
    button.label_widget:free()
    button.label_widget.alpha = true
    button.action_label = label
    return button
end

local function linkedQuote(panel, action, align)
    if not action then return panel end
    local row = HorizontalGroup:new{ align = align or "center", panel, action }
    return tappableQuote(Quote.panel(row, 0), action)
end

local CardView = TextViewer:extend{ frame_refresh_mode = "ui" }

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

function CardView:buildHeader(inset)
    local target = touchTarget()
    local gap = Size.padding.default
    local label_gap = Size.padding.large
    local icon_size = math.min(target,
        Screen:scaleBySize(G_defaults:readSetting("DGENERIC_ICON_SIZE") * TitleBar.left_icon_size_ratio))
    local before = math.floor((target - icon_size) / 2)
    local after = target - icon_size - before
    local function iconButton(icon, callback, allow_flash, left)
        left = left or before
        return IconButton:new{
            icon = icon, width = icon_size, height = icon_size,
            padding_top = before, padding_bottom = after,
            padding_left = left, padding_right = target - icon_size - left,
            show_parent = self, callback = callback, allow_flash = allow_flash,
        }
    end
    local menu_inset = math.max(0, TitleBar.button_padding - gap)
    local menu = iconButton("appbar.menu", function() self:onShowMenu() end, true, menu_inset)
    local title_offset = menu_inset + icon_size + TitleBar.title_h_padding
    local controls = HorizontalGroup:new{ align = "center" }
    local navigation = self.navigation
    local page_label, close_inset
    if navigation and navigation.count > 1 then
        local page_face = Font:getFace("cfont", math.max(22, G_reader_settings:readSetting("dict_font_size") or 20))
        local function counter(index, count)
            return TextWidget:new{
                text = T("%1 / %2", index, count), face = page_face, padding = 0,
            }
        end
        local position = counter(navigation.index, navigation.count)
        -- Reserve room for the widest digits so the arrows stay put past card 9.
        local widest_digit, digit_width = "0", 0
        for digit = 0, 9 do
            local glyph = TextWidget:new{ text = tostring(digit), face = page_face, padding = 0 }
            local width = glyph:getWidth()
            glyph:free()
            if width > digit_width then widest_digit, digit_width = tostring(digit), width end
        end
        local widest = counter(widest_digit:rep(#tostring(navigation.count)), navigation.count)
        local counter_width = math.max(position:getWidth(), widest:getWidth())
        widest:free()
        local pager_width = math.max(2 * (target + Size.padding.small), counter_width + 2 * (icon_size + gap))
        local arrow_inset = math.floor((pager_width - counter_width) / 2) - icon_size - gap
        close_inset = math.max(0, before - arrow_inset)
        local mirrored = BD.mirroredUILayout()
        local function arrow(icon, step, enabled, left)
            local button = iconButton(icon, function() if enabled then navigation.show(step) end end, false, left)
            button.enabled = enabled
            if not enabled then button.image.dim = true end
            return button
        end
        self.previous_card = arrow(mirrored and "chevron.right" or "chevron.left", -1, navigation.index > 1, arrow_inset)
        self.next_card = arrow(mirrored and "chevron.left" or "chevron.right", 1, navigation.index < navigation.count,
            target - icon_size - arrow_inset)
        local ink = RenderText:sizeUtf8Text(0, nil, page_face, position.text)
        page_label = FrameContainer:new{
            overlap_align = "center", padding = 0, bordersize = 0,
            padding_top = math.floor((target - ink.y_top - ink.y_bottom) / 2)
                + ink.y_top - position:getBaseline(),
            position,
        }
        -- Let the counter use the inner padding of the arrow targets. Its center stays untappable.
        controls[1] = OverlapGroup:new{
            HorizontalGroup:new{
                self.previous_card, HorizontalSpan:new{ width = pager_width - 2 * target }, self.next_card,
            },
            page_label,
        }
        controls[2] = HorizontalSpan:new{ width = 2 }
    end
    local close = iconButton("close", function() self:onClose() end, false, close_inset)
    table.insert(controls, close)

    local width = self.width - 3 * gap - title_offset - controls:getSize().w
    local title = TextWidget:new{
        text = self.item.word:gsub("[\r\n]+", " "), face = TitleBar.title_face_not_fullscreen,
        padding = 0, max_width = width,
    }
    self.show_full_word = title:isTruncated()
    if self.show_full_word then title:setText(_("Details")) end
    self.title = title.text
    local labels = HorizontalGroup:new{ align = "top", title }
    self.schedule_widget = TextWidget:new{ text = self.schedule, face = list_info_face, fgcolor = subtitle_color, padding = 0 }
    local schedule_row
    if not self.show_full_word and title:getWidth() + label_gap + self.schedule_widget:getWidth() <= width then
        labels[2] = HorizontalSpan:new{ width = label_gap }
        labels[3] = FrameContainer:new{
            padding = 0, bordersize = 0,
            padding_top = title:getBaseline() - self.schedule_widget:getBaseline(),
            self.schedule_widget,
        }
    else
        self.schedule_widget:free()
        self.schedule_widget = TextBoxWidget:new{
            text = self.schedule, face = list_info_face, fgcolor = subtitle_color,
            width = self.width - 2 * inset, auto_para_direction = true,
            alignment = BD.mirroredUILayout() and "left" or "right", alignment_strict = true,
        }
        schedule_row = FrameContainer:new{
            padding = 0, padding_left = inset, padding_right = inset,
            padding_top = gap, padding_bottom = gap, bordersize = 0, self.schedule_widget,
        }
    end

    -- Use the Dictionary's visual gap while keeping the menu's full touch area.
    local heading = FrameContainer:new{
        padding = 0, bordersize = 0, padding_left = title_offset,
        padding_top = math.max(0, math.floor((target - labels:getSize().h) / 2)),
        labels,
    }
    local leading = OverlapGroup:new{ menu, heading }
    local header = FrameContainer:new{
        padding = 0, bordersize = 0,
        left_button = menu, right_button = close, title_widget = title, labels = labels, page_label = page_label,
        heading = heading,
        VerticalGroup:new{
            VerticalSpan:new{ width = gap },
            HorizontalGroup:new{
                align = "center",
                HorizontalSpan:new{ width = gap }, leading,
                HorizontalSpan:new{ width = self.width - 2 * gap - leading:getSize().w - controls:getSize().w }, controls,
                HorizontalSpan:new{ width = gap },
            },
            VerticalSpan:new{ width = gap },
            LineWidget:new{ dimen = Geom:new{ w = self.width, h = Size.line.thick } },
        },
    }
    return header, schedule_row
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

function CardView:init(reinit)
    local inset = self.text_padding + self.text_margin
    local padding = Size.padding.default
    local header, schedule_row = self:buildHeader(inset)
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
    local definition_source = not self.comparison and definitionSource(self.item)
    self.text, self.definition_copy_end = definitionText(self.item, self.show_full_word, false, definition_source)
    local desired_definition, min_definition, glyph_overflow = definitionHeight(self.text, self.width, inset, face)
    if self.fixed_preview then
        available = available - glyph_overflow
    end
    local source, quote, source_action
    local saved_heading, new_heading, new_text, new_height
    local saved_position, new_position
    if self.comparison then
        if reinit then
            saved_position = self.scroll_text_w.comparison_position
            new_position = self.new_definition_scroll.comparison_position
        else
            new_position = self.navigation.new_definition_position
        end
        saved_heading = comparisonHeading(_("Saved definition"), inset, self.width)
        new_heading = comparisonHeading(_("New definition"), inset, self.width)
        new_text = self.comparison.entry.note
        local desired_new, _, new_overflow = definitionHeight(new_text, self.width, inset, face)
        local budget = available - saved_heading:getSize().h - new_heading:getSize().h - Size.line.thin
            - glyph_overflow - new_overflow
        -- Either short section gives its unused space to the long one.
        available = math.min(desired_definition, math.max(math.floor(budget / 2), budget - desired_new))
        new_height = math.min(desired_new, budget - available)
    elseif self.quote then
        source_action = self.open_source and quoteArrow(_("View in book"), self.open_source)
        local quote_width = self.width - 2 * inset - (source_action and source_action:getSize().w or 0)
        local book = FrameContainer:new{
            padding = 0, padding_left = padding, padding_right = padding, padding_top = padding,
            bordersize = 0,
            TextWidget:new{
                text = self.book_label, face = list_info_face, bold = true, fgcolor = Quote.ink,
                max_width = quote_width - 2 * padding,
            },
        }
        local remaining = available - book:getSize().h - padding
        -- Fit short content to its text and share the viewport when both sections overflow.
        local quote_height = math.min(
            math.max(remaining - desired_definition, math.floor(remaining * 0.45)),
            remaining - math.min(desired_definition, min_definition))
        quote = Quote.body(self.quote, quote_width, quote_height, self)
        if source_action and quote[1].v_scroll_bar then
            -- Swipes and the scrollbar navigate the quote. A tap opens the book.
            quote[1].ges_events.TapScrollText = nil
        end
        source = linkedQuote(Quote.panel(VerticalGroup:new{ align = "left", book, quote }, 0),
            source_action, "top")
        available = available - source:getSize().h - padding
    end
    -- TextViewer sizes its scroll viewport using its own title bar's height.
    self.height = self.title_height + dock_height + math.min(desired_definition, available)
    local previous_frame = reinit and self.frame.dimen
    if reinit then self.frame:free() end
    TextViewer.init(self, reinit)
    attachDefinitionSource(self.scroll_text_w, definition_source)
    local native_titlebar = self.titlebar
    local group = self.frame[1]
    self.titlebar = header
    group[1] = header
    if self.comparison then
        self.new_definition_scroll = ScrollTextWidget:new{
            text = new_text, face = self.scroll_text_w.face, fgcolor = self.fgcolor, dialog = self,
            width = self.width - 2 * inset, height = new_height - 2 * inset,
            alignment = self.alignment, justified = self.justified, lang = self.lang,
            para_direction_rtl = self.para_direction_rtl, auto_para_direction = self.auto_para_direction,
            alignment_strict = self.alignment_strict,
        }
        alignComparisonText(self.scroll_text_w)
        alignComparisonText(self.new_definition_scroll)
        restoreComparisonPosition(self.scroll_text_w, saved_position)
        restoreComparisonPosition(self.new_definition_scroll, new_position)
        table.insert(group, 2, saved_heading)
        table.insert(group, 4, LineWidget:new{ dimen = Geom:new{ w = self.width, h = Size.line.thin } })
        table.insert(group, 5, new_heading)
        self.new_definition_frame = FrameContainer:new{
            padding = inset, bordersize = 0, self.new_definition_scroll,
        }
        table.insert(group, 6, self.new_definition_frame)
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
        if source_action then table.insert(layout, 2, { source_action }) end
        if self.previous_card then
            table.insert(layout, 2, { self.previous_card, self.next_card })
        end
    end
    native_titlebar:free()
    group:resetLayout()
    self.source_quote = quote
    self.source_action = source_action
    local size = self.frame:getSize()
    local screen_width, screen_height = Screen:getWidth(), Screen:getHeight()
    local center_x = math.floor((screen_width - size.w) / 2)
    local center_y = math.floor((screen_height - size.h) / 2)
    local left, top = center_x, self.fixed_top or center_y
    if self.owner_frame then
        local owner = self.owner_frame
        left = math.max(0, math.min(owner.x + math.floor((owner.w - size.w) / 2), screen_width - size.w))
        if self.center_in_owner then
            local margin = self.comparison_margin or 0
            top = math.max(margin, math.min(owner.y + math.floor((owner.h - size.h) / 2),
                screen_height - size.h - margin))
        end
    end
    self.movable:setMovedOffset(Geom:new{
        x = left - center_x,
        y = top - center_y,
    })
    if previous_frame then UIManager:setDirty("all", self.frame_refresh_mode, previous_frame) end
end

return {
    Card = CardView,
    quoteArrow = quoteArrow,
    linkedQuote = linkedQuote,
    definitionSource = definitionSource,
    definitionText = definitionText,
    attachDefinitionSource = attachDefinitionSource,
}
