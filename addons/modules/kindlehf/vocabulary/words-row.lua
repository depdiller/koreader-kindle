local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local CheckMark = require("ui/widget/checkmark")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local InputContainer = require("ui/widget/container/inputcontainer")
local Screen = require("device").screen
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local _ = require("gettext")
local T = require("ffi/util").template

local Row = {}
local word_face = Font:getFace("cfont", 18)
local info_face = Font:getFace("cfont", 14)

local function inputZone(width, height, child, tap, hold)
    local zone = InputContainer:new{ dimen = Geom:new{ w = width, h = height }, child }
    local function area()
        local box = zone.dimen
        -- Geom:contains includes its right edge. Each seam pixel belongs to one zone.
        return Geom:new{ x = box.x, y = box.y, w = box.w - 1, h = box.h }
    end
    zone.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = area } },
        Hold = { GestureRange:new{ ges = "hold", range = area } },
    }
    function zone:onTap()
        tap()
        return true
    end
    function zone:onHold()
        hold()
        return true
    end
    return zone
end

function Row.new(spec)
    local pad = Size.padding.default
    local text_width = spec.width - spec.check_width
    local word_width = text_width - 2 * pad
    local book = (spec.book_title or ""):gsub("[\r\n]+", " ")
    if spec.due then book = book == "" and _("Due") or T(_("Due · %1"), book) end
    local text_group = VerticalGroup:new{
        align = "left",
        TextWidget:new{
            text = spec.word:gsub("[\r\n]+", " "), face = word_face,
            bold = true, max_width = word_width,
        },
        VerticalSpan:new{ width = Screen:scaleBySize(2) },
        TextWidget:new{
            text = book, face = info_face, fgcolor = Blitbuffer.COLOR_GRAY_6,
            max_width = word_width,
        },
    }
    local text_y = math.floor((spec.height - text_group:getSize().h) / 2)
    local check = CenterContainer:new{
        dimen = Geom:new{ w = spec.check_width, h = spec.height },
        CheckMark:new{ checked = spec.selected, face = Font:getFace("smallinfofont") },
    }
    local text = FrameContainer:new{
        width = text_width, height = spec.height, bordersize = 0,
        padding = 0, padding_left = pad, padding_top = math.max(text_y, 0), text_group,
    }
    return FrameContainer:new{
        width = spec.width, height = spec.height, padding = 0, bordersize = 0,
        background = spec.selected and Blitbuffer.COLOR_LIGHT_GRAY or Blitbuffer.COLOR_WHITE,
        HorizontalGroup:new{
            inputZone(spec.check_width, spec.height, check, spec.toggle, spec.toggle),
            inputZone(text_width, spec.height, text, spec.open, spec.toggle),
        },
    }
end

return Row
