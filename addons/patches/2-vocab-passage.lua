local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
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

function Passage:init()
    self.dimen = Screen:getSize()
    self.titlebar = TitleBar:new{
        fullscreen = true,
        title = T(_("Page %1 of %2"), self.page, self.page_count),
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
    local inset = Size.padding.small + self.border
    self.image_top = math.max(self.titlebar:getHeight(), close:getSize().h)
    self.image_width = self.dimen.w - 2 * inset
    self.image_height = self.dimen.h - self.image_top - 2 * inset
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
    local content_y = y + self.image_top
    if self.image then
        local w, h = self.image:getWidth(), self.image:getHeight()
        local image_x = x + math.floor((self.dimen.w - w) / 2)
        local image_y = content_y + math.floor((self.dimen.h - self.image_top - h) / 2)
        bb:blitFrom(self.image, image_x, image_y, 0, 0, w, h)
        local border = self.border
        bb:paintBorder(image_x - border, image_y - border, w + 2 * border, h + 2 * border,
            border, Blitbuffer.COLOR_BLACK)
    elseif self.status then
        self.status:paintTo(bb, x + math.floor((self.dimen.w - self.status:getWidth()) / 2),
            content_y + math.floor((self.dimen.h - self.image_top - self.status:getSize().h) / 2))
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
    self.titlebar:setTitle(T(_("Page %1 of %2"), page, self.page_count), true)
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
    self.thumbnails:getPageThumbnail(page, self.image_width, self.image_height, batch, finish)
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
    local direction = BD.flipDirectionIfMirroredUILayout(gesture.direction)
    if direction == "west" then return self:onNextPage() end
    if direction == "east" then return self:onPrevPage() end
    return true
end

function Passage:onTap(_, gesture)
    if not self.image and not self.page_request and gesture.pos.y >= self.image_top then
        self:loadPage(self.page)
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
    local page = reader.rolling and document:getPageFromXPointer(position) or position
    if page and page >= 1 and page <= page_count then return page, page_count end
end

local function show(owner, reader, page, page_count)
    local view = Passage:new{
        thumbnails = reader.thumbnail, document = reader.document,
        page = page, page_count = page_count,
    }
    Ownership.show(owner, view, "_book_passage")
    view:loadPage(page)
end

package.loaded.kindle_vocab_passage = { pageFor = pageFor, show = show }
