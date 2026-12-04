local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local Layout = require("kindle_action_layout")
local Ownership = require("kindle_dialog_ownership")
local _ = require("gettext")
local T = require("ffi/util").template
local Screen = Device.screen

local Passage = InputContainer:extend{
    modal = true,
    covers_fullscreen = true,
    stop_events_propagation = true,
}

local function tapBounds(zone, screen)
    return Geom:new{
        x = screen.w * zone.ratio_x, y = screen.h * zone.ratio_y,
        w = screen.w * zone.ratio_w, h = screen.h * zone.ratio_h,
    }
end

function Passage:init()
    self.dimen = Screen:getSize()
    self.titlebar = TitleBar:new{
        title = T(_("Page %1"), self.page),
        close_callback = function() self:onClose() end,
        show_parent = self,
    }
    self[1] = self.titlebar
    local close = self.titlebar.right_button
    local size, target = close:getSize(), Layout.target()
    if size.w < target or size.h < target then
        close.padding_left = close.padding_left + math.max(0, target - size.w)
        close.padding_bottom = close.padding_bottom + math.max(0, target - size.h)
        close:update()
    end
    self.border = Size.border.thin
    local inset = Size.padding.default + self.border
    self.header_height = math.max(self.titlebar:getHeight(), close:getSize().h)
    self.page_area = Geom:new{
        x = inset, y = self.header_height + inset,
        w = self.dimen.w - 2 * inset, h = self.dimen.h - self.header_height - 2 * inset,
    }
    local forward, backward = self.reader_view:getTapZones()
    self.tap_forward = tapBounds(forward, self.dimen)
    self.tap_backward = tapBounds(backward, self.dimen)
    self.ges_events.Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } }
    self.ges_events.Tap = { GestureRange:new{ ges = "tap", range = self.dimen } }
    if Device:hasKeys() then
        local groups = Device.input.group
        self.key_events.Close = {{ groups.Back }}
        self.key_events.PrevPage = {{ groups.PgBack }}
        self.key_events.NextPage = {{ groups.PgFwd }}
    end
end

function Passage:paintTo(bb, x, y)
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, Blitbuffer.COLOR_WHITE)
    local area = self.page_area
    local center_x, center_y = x + area.x + area.w / 2, y + area.y + area.h / 2
    if self.image then
        local w, h = self.image:getWidth(), self.image:getHeight()
        local image_x = math.floor(center_x - w / 2)
        local image_y = math.floor(center_y - h / 2)
        bb:blitFrom(self.image, image_x, image_y, 0, 0, w, h)
        local border = self.border
        bb:paintBorder(image_x - border, image_y - border, w + 2 * border, h + 2 * border,
            border, Blitbuffer.COLOR_BLACK)
    elseif self.status then
        self.status:paintTo(bb, math.floor(center_x - self.status:getWidth() / 2),
            math.floor(center_y - self.status:getSize().h / 2))
    end
    self.titlebar:paintTo(bb, x, y)
end

function Passage:cancelPageRequest()
    if self.page_request then
        self.thumbnails:cancelPageThumbnailRequests(self.page_request)
        self.page_request = nil
    end
    if self.page_timeout then
        UIManager:unschedule(self.page_timeout)
        self.page_timeout = nil
    end
end

function Passage:setStatus(text)
    if self.status then self.status:free() end
    self.status = text and TextWidget:new{
        text = text, face = Font:getFace("cfont"), max_width = math.floor(self.dimen.w * 0.9),
    } or nil
end

function Passage:loadPage(page)
    self:cancelPageRequest()
    if self.image then
        self.image:free()
        self.image = nil
    end
    self.page = page
    self.titlebar:setTitle(T(_("Page %1"), page), true)
    self:setStatus(_("Loading…"))
    local function refresh()
        UIManager:setDirty(self, "ui", self.dimen)
    end
    local batch = {}
    self.page_request = batch
    local function finish(tile)
        if self.page_request ~= batch then return end
        self:cancelPageRequest()
        -- ReaderThumbnail owns its cache buffers and may evict one while we are open.
        self.image = tile and tile.bb:copy()
        self:setStatus(not self.image and _("Unable to display page. Tap to retry.") or nil)
        refresh()
    end
    self.page_timeout = function() finish(nil) end
    UIManager:scheduleIn(15, self.page_timeout)
    self.thumbnails:getPageThumbnail(page, self.page_area.w, self.page_area.h, batch, finish)
    refresh()
end

function Passage:turn(direction)
    local page = direction < 0 and self.document:getPrevPage(self.page) or self.document:getNextPage(self.page)
    if page >= 1 and page <= self.page_count and page ~= self.page then self:loadPage(page) end
    return true
end

function Passage:onPrevPage()
    return self:turn(-1)
end

function Passage:onNextPage()
    return self:turn(1)
end

function Passage:onSwipe(_, gesture)
    if G_reader_settings:isTrue("page_turns_disable_swipe") then return true end
    local direction = BD.flipDirectionIfMirroredUILayout(gesture.direction)
    if direction == "west" or direction == "east" then
        local forward = (direction == "west") ~= (self.reader_view.inverse_reading_order == true)
        return self:turn(forward and 1 or -1)
    end
    return true
end

function Passage:onTap(_, gesture)
    if gesture.pos.y < self.header_height then return true end
    if not self.image and not self.page_request then
        self:loadPage(self.page)
    elseif G_reader_settings:nilOrFalse("page_turns_disable_tap") then
        if self.tap_backward:contains(gesture.pos) then return self:onPrevPage() end
        if self.tap_forward:contains(gesture.pos) then return self:onNextPage() end
    end
    return true
end

function Passage:onClose()
    Ownership.close(self)
    return true
end

Passage.onBack = Passage.onClose
Passage.onScreenResize = Passage.onClose

function Passage:onCloseWidget()
    self:cancelPageRequest()
    if self.image then self.image:free() end
    self:setStatus(nil)
    self:free()
end

local function pageFor(reader, position)
    local thumbnails = reader and reader.thumbnail
    if not (position and thumbnails and thumbnails.thumbnails_requests) then return end
    local document = reader.document
    local page_count = document:getPageCount()
    local page = position
    if reader.rolling then page = document:getPageFromXPointer(position) end
    if type(page) == "number" and page >= 1 and page <= page_count and page % 1 == 0 then
        return page, page_count
    end
end

local function show(owner, reader, page, page_count)
    local view = Passage:new{
        thumbnails = reader.thumbnail, document = reader.document, reader_view = reader.view,
        page = page, page_count = page_count,
    }
    Ownership.show(owner, view, "_book_passage")
    view:loadPage(page)
end

package.loaded.kindle_vocab_passage = { pageFor = pageFor, show = show }
