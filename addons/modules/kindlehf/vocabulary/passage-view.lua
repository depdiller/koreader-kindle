local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local IconButton = require("ui/widget/iconbutton")
local InputContainer = require("ui/widget/container/inputcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Layout = require("kindle_action_layout")
local _ = require("gettext")
local T = require("ffi/util").template
local Screen = Device.screen

local Passage = InputContainer:extend{
    modal = true,
    covers_fullscreen = true,
    stop_events_propagation = true,
}

local function tapBounds(zone, area)
    return Geom:new{
        x = area.x + area.w * zone.ratio_x, y = area.y + area.h * zone.ratio_y,
        w = area.w * zone.ratio_w, h = area.h * zone.ratio_h,
    }
end

local function buildPager(self, target, inset)
    local glyph = Screen:scaleBySize(G_defaults:readSetting("DGENERIC_ICON_SIZE") * 0.6)
    local padding = math.floor((target - glyph) / 2)
    local function tool(icon, callback)
        return IconButton:new{
            icon = icon, width = glyph, height = glyph,
            padding_left = padding, padding_top = padding,
            padding_right = target - glyph - padding, padding_bottom = target - glyph - padding,
            allow_flash = false, callback = callback,
        }
    end
    local inverse = self.reader.view.inverse_reading_order
    local left_icon = BD.mirroredUILayout() and "chevron.right" or "chevron.left"
    local right_icon = BD.mirroredUILayout() and "chevron.left" or "chevron.right"
    local left = tool(left_icon, function() self:turn(inverse and 1 or -1) end)
    local right = tool(right_icon, function() self:turn(inverse and -1 or 1) end)
    self.previous_button = inverse and right or left
    self.next_button = inverse and left or right
    self.page_label = TextWidget:new{ text = "", face = Font:getFace("pgfont"), padding = 0 }
    local label_width = math.min(self.dimen.w - 4 * target - 4 * inset, 3 * target)
    self.page_label.max_width = label_width
    self.pager = CenterContainer:new{
        dimen = Geom:new{ w = self.dimen.w, h = target },
        HorizontalGroup:new{ align = "center", left,
            CenterContainer:new{ dimen = Geom:new{ w = label_width, h = target }, self.page_label },
            right,
        },
    }
    self.close_button = tool("close", function() self:onClose() end)
    self.close_x = BD.mirroredUILayout() and inset or self.dimen.w - target - inset
    self[1], self[2] = self.pager, self.close_button
end

local function bindInput(self, body)
    local forward, backward = self.reader.view:getTapZones()
    self.tap_forward, self.tap_backward = tapBounds(forward, body), tapBounds(backward, body)
    self.ges_events.Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } }
    self.ges_events.Tap = { GestureRange:new{ ges = "tap", range = body } }
    if Device:hasKeys() then
        local groups = Device.input.group
        self.key_events.Close = {{ groups.Back }}
        self.key_events.PrevPage = {{ groups.PgBack }}
        self.key_events.NextPage = {{ groups.PgFwd }}
    end
end

function Passage:init()
    self.dimen = Screen:getSize()
    local target = Layout.target()
    local inset = Size.padding.default
    self.rotation = Screen:getRotationMode()
    self.pager_top = self.dimen.h - target - inset
    local body = Geom:new{ x = 0, y = 0, w = self.dimen.w, h = self.pager_top }
    self.page_area = Geom:new{
        x = inset, y = inset, w = body.w - 2 * inset, h = body.h - 2 * inset,
    }
    local pager_region = Geom:new{ x = 0, y = self.pager_top, w = self.dimen.w, h = target }
    self.page_refresh_region = self.page_area:combine(pager_region)

    buildPager(self, target, inset)
    bindInput(self, body)
end

function Passage:viewportChanged()
    return self.dimen.w ~= Screen:getWidth() or self.dimen.h ~= Screen:getHeight()
        or self.rotation ~= Screen:getRotationMode()
end

function Passage:paintTo(bb, x, y)
    if self:viewportChanged() then
        UIManager:nextTick(function() self:onClose() end)
        return
    end
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, Blitbuffer.COLOR_WHITE)
    local area = self.page_area
    local center_x, center_y = x + area.x + area.w / 2, y + area.y + area.h / 2
    if self.image then
        local w, h = self.image:getWidth(), self.image:getHeight()
        local image_x = math.floor(center_x - w / 2)
        local image_y = math.floor(center_y - h / 2)
        bb:blitFrom(self.image, image_x, image_y, 0, 0, w, h)
    elseif self.status then
        self.status:paintTo(bb, math.floor(center_x - self.status:getWidth() / 2),
            math.floor(center_y - self.status:getSize().h / 2))
    end
    local line = Size.border.thin
    bb:paintRect(x, y + self.pager_top - line, self.dimen.w, line, Blitbuffer.COLOR_GRAY)
    self.pager:paintTo(bb, x, y + self.pager_top)
    self.close_button:paintTo(bb, x + self.close_x, y + self.pager_top)
end

function Passage:onShow()
    UIManager:setDirty(self, "ui", self.dimen)
end

function Passage:setStatus(text)
    if self.status then self.status:free() end
    self.status = text and TextWidget:new{
        text = text, face = Font:getFace("cfont"), max_width = math.floor(self.dimen.w * 0.9),
    } or nil
end

function Passage:updateArrows(available)
    self.previous_button.image.dim = not (available and self:neighbor(-1))
    self.next_button.image.dim = not (available and self:neighbor(1))
end

function Passage:display(page, tile, available)
    if self.image then
        self.image:free()
        self.image = nil
    end
    if tile then
        -- ReaderThumbnail owns its cache buffers. It renders two separately numbered
        -- EPUB pages side by side, with the requested page first. Keep only that page.
        local bb = tile.bb
        if self.split_spread then bb = bb:viewport(0, 0, math.floor(bb:getWidth() / 2), bb:getHeight()) end
        self.image = bb:copy()
    end
    self:updateArrows(available)
    self.page_label:setText(available and T(_("Page %1"), page) or "")
    if not available and self.on_source_lost then
        self.on_source_lost()
        self.on_source_lost = nil
    end
    local status = not available and _("This passage is no longer available.")
        or not self.image and _("Unable to display page. Tap to retry.") or nil
    self:setStatus(status)
    UIManager:setDirty(self, "ui", self.page_refresh_region)
end

function Passage:loading(page)
    self:updateArrows(true)
    self.page_label:setText(T(_("Page %1"), page))
    self:setStatus(_("Loading…"))
    UIManager:setDirty(self, "ui", self.page_refresh_region)
end

function Passage:releasePage()
    if self.image then
        self.image:free()
        self.image = nil
    end
    self:setStatus(nil)
    self:free()
    -- Resolve the extent after the reader has applied any pending rotation.
    UIManager:setDirty(nil, function() return "ui", Screen:getSize() end)
end

return Passage
