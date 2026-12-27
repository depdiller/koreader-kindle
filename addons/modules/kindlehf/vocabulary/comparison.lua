local Font = require("ui/font")
local Size = require("ui/size")
local Geom = require("ui/geometry")
local Blitbuffer = require("ffi/blitbuffer")
local FrameContainer = require("ui/widget/container/framecontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local TextWidget = require("ui/widget/textwidget")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local _ = require("gettext")

local subtitle_color = Blitbuffer.COLOR_GRAY_6
local list_info_face = Font:getFace("cfont", 14)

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

-- Capture both logical offsets before TextViewer frees the old scroll widgets.
local function measure(self, reinit, saved, definition, layout)
    local inset = saved.inset
    local saved_position, new_position
    if reinit then
        saved_position = self.scroll_text_w.comparison_position
        new_position = self.new_definition_scroll.comparison_position
    else
        new_position = self.navigation.new_definition_position
    end
    local saved_heading = comparisonHeading(_("Saved definition"), inset, self.width)
    local new_heading = comparisonHeading(_("New definition"), inset, self.width)
    local text = self.comparison.entry.note
    local desired_new, _, new_overflow = definition.height(text, self.width, inset, saved.face)
    local budget = saved.available - saved_heading:getSize().h - new_heading:getSize().h - Size.line.thin
        - saved.overflow - new_overflow
    local saved_height, new_height = layout.comparison(budget, saved.desired, desired_new)
    return {
        saved_heading = saved_heading, new_heading = new_heading, text = text,
        saved_position = saved_position, new_position = new_position,
        saved_height = saved_height, new_height = new_height,
    }
end

local function attach(self, group, inset, pair, scroll)
    self.new_definition_scroll = ScrollTextWidget:new{
        text = pair.text, face = self.scroll_text_w.face, fgcolor = self.fgcolor, dialog = self,
        width = self.width - 2 * inset, height = pair.new_height - 2 * inset,
        alignment = self.alignment, justified = self.justified, lang = self.lang,
        para_direction_rtl = self.para_direction_rtl, auto_para_direction = self.auto_para_direction,
        alignment_strict = self.alignment_strict,
    }
    scroll.align(self.scroll_text_w)
    scroll.align(self.new_definition_scroll)
    scroll.restore(self.scroll_text_w, pair.saved_position)
    scroll.restore(self.new_definition_scroll, pair.new_position)
    table.insert(group, 2, pair.saved_heading)
    table.insert(group, 4, LineWidget:new{ dimen = Geom:new{ w = self.width, h = Size.line.thin } })
    table.insert(group, 5, pair.new_heading)
    self.new_definition_frame = FrameContainer:new{
        padding = inset, bordersize = 0, self.new_definition_scroll,
    }
    table.insert(group, 6, self.new_definition_frame)
end

return { measure = measure, attach = attach }
