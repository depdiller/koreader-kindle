local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local CheckMark = require("ui/widget/checkmark")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalSpan = require("ui/widget/horizontalspan")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local InputContainer = require("ui/widget/container/inputcontainer")
local Screen = require("device").screen
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local _ = require("gettext")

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

local function buildDetails(spec, word_width, pad)
    local due_widget
    local book_max_w = word_width
    if spec.due then
        due_widget = TextWidget:new{
            text = _("Due"), face = info_face, bold = true,
            fgcolor = Blitbuffer.COLOR_GRAY_3,
            padding = 0,
            max_width = math.floor(word_width / 2),
        }
        book_max_w = book_max_w - due_widget:getWidth() - pad
    end
    local book_widget = TextWidget:new{
        text = (spec.book_title or ""):gsub("[\r\n]+", " "),
        face = info_face, fgcolor = Blitbuffer.COLOR_GRAY_6, padding = 0, max_width = book_max_w,
    }
    local details = HorizontalGroup:new{ align = "center", book_widget }
    if due_widget then
        table.insert(details, HorizontalSpan:new{
            width = word_width - book_widget:getWidth() - due_widget:getWidth(),
        })
        table.insert(details, due_widget)
    end
    return details
end

local function buildText(spec, word_width, pad)
    local word_widget = TextWidget:new{
        text = spec.word:gsub("[\r\n]+", " "),
        face = word_face,
        bold = true,
        padding = 0,
        max_width = word_width,
    }

    local details = buildDetails(spec, word_width, pad)
    local text_group = VerticalGroup:new{
        align = "left", word_widget, VerticalSpan:new{ width = Screen:scaleBySize(2) }, details,
    }
    if spec.excerpt and spec.excerpt ~= "" then
        table.insert(text_group, 3, TextWidget:new{
            text = spec.excerpt:gsub("%s+", " "):match("^%s*(.-)%s*$"),
            face = info_face, padding = 0, max_width = word_width,
        })
    end
    return text_group
end

function Row.new(spec)
    local pad = Size.padding.default
    local text_width = spec.width - spec.check_width
    local word_width = text_width - 2 * pad
    local text_group = buildText(spec, word_width, pad)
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
