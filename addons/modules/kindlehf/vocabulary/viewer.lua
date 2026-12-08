local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local Screen = require("device").screen
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")

local Viewer = {}
local list_info_face = Font:getFace("cfont", 14)
local subtitle_color = Blitbuffer.COLOR_GRAY_6

function Viewer.fitHeight(self, maximum, inset, min_lines)
    if #self.text > 2048 then return maximum end
    local settings = G_reader_settings:readSetting("textviewer_text_types", {})
    local lookup = settings[self.text_type] or self.text_types[self.text_type]
    local face = Font:getFace(lookup.monospace_font and "smallinfont" or "x_smallinfofont", lookup.font_size)
    local measure = TextBoxWidget:new{
        text = self.text, face = face, auto_para_direction = true, for_measurement_only = true,
        width = self.width - 2 * inset - ScrollTextWidget.scroll_bar_width - ScrollTextWidget.text_scroll_span,
    }
    local body_h = math.max(min_lines, measure:getAllLineCount()) * measure:getLineHeight() + 2 * inset
    measure:free()
    local dock = ButtonTable:new{
        width = self.width - 2 * self.button_padding, buttons = self.buttons_table, zero_sep = true,
    }
    local height = self.title_height + body_h + dock:getSize().h
    dock:free()
    return math.min(maximum, height)
end

Viewer.Card = TextViewer:extend{}

function Viewer.Card:init(reinit)
    local inset = self.text_padding + self.text_margin
    local schedule = FrameContainer:new{
        padding = 0, padding_left = inset, padding_right = inset, padding_top = Size.padding.default,
        bordersize = 0,
        TextBoxWidget:new{
            text = self.schedule, face = list_info_face, fgcolor = subtitle_color,
            width = self.width - 2 * inset, auto_para_direction = true,
        },
    }
    local available_h = self.max_frame_height - 2 * Size.border.window - schedule:getSize().h
    self.height = Viewer.fitHeight(self, available_h, inset, 3)
    local previous_frame = reinit and self.frame.dimen
    if reinit then self.frame:free() end
    TextViewer.init(self, reinit)
    -- Keep the glyph size and expand its touch target.
    for _, button in ipairs({ self.titlebar.left_button, self.titlebar.right_button }) do
        local extra_height = self.touch_target - button:getSize().h
        if extra_height > 0 then
            button.padding_bottom = button.padding_bottom + extra_height
            button:update()
        end
    end
    local group = self.frame[1]
    table.insert(group, 2, schedule)
    group:resetLayout()
    self.schedule_widget = schedule[1]
    if self.owner_frame then
        local size = self.frame:getSize()
        local owner = self.owner_frame
        local function offset(origin, length, frame_length, screen_length)
            local centered = origin + math.floor((length - frame_length) / 2)
            return math.max(0, math.min(centered, screen_length - frame_length))
                - math.floor((screen_length - frame_length) / 2)
        end
        self.movable:setMovedOffset(Geom:new{
            x = offset(owner.x, owner.w, size.w, Screen:getWidth()),
            y = offset(owner.y, owner.h, size.h, Screen:getHeight()),
        })
    end
    if previous_frame then UIManager:setDirty("all", "partial", previous_frame) end
end

return Viewer
