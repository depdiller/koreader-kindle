local Device = require("device")
local Screen = Device.screen
local BD = require("ui/bidi")
local Font = require("ui/font")
local Size = require("ui/size")
local Geom = require("ui/geometry")
local RenderText = require("ui/rendertext")
local Blitbuffer = require("ffi/blitbuffer")
local FrameContainer = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconButton = require("ui/widget/iconbutton")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local TitleBar = require("ui/widget/titlebar")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local TextWidget = require("ui/widget/textwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local _ = require("gettext")
local T = require("ffi/util").template
local Layout = require("kindle_action_layout")

local subtitle_color = Blitbuffer.COLOR_GRAY_6
local list_info_face = Font:getFace("cfont", 14)
local touchTarget = Layout.target

local function buildCounter(navigation)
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
    return page_face, position, counter_width
end

local function addPager(self, controls, iconButton, target, icon_size, before)
    local navigation = self.navigation
    local gap = Size.padding.default
    local page_face, position, counter_width = buildCounter(navigation)
    local pager_width = math.max(2 * (target + Size.padding.small), counter_width + 2 * (icon_size + gap))
    local arrow_inset = math.floor((pager_width - counter_width) / 2) - icon_size - gap
    local close_inset = math.max(0, before - arrow_inset)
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
    local page_label = FrameContainer:new{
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
    return page_label, close_inset
end

local function buildLabels(self, width, inset)
    local label_gap = Size.padding.large
    local gap = Size.padding.default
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

    return title, labels, schedule_row
end

return function(self, inset)
    local target = touchTarget()
    local gap = Size.padding.default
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
        page_label, close_inset = addPager(self, controls, iconButton, target, icon_size, before)
    end
    local close = iconButton("close", function() self:onClose() end, false, close_inset)
    table.insert(controls, close)

    local width = self.width - 3 * gap - title_offset - controls:getSize().w
    local title, labels, schedule_row = buildLabels(self, width, inset)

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
