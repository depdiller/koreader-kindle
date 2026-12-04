local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Ownership = require("kindle_dialog_ownership")
local Layout = require("kindle_action_layout")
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
    local target = Layout.target()
    local mirrored = BD.mirroredUILayout()
    self[1] = ButtonTable:new{
        width = self.dimen.w,
        buttons = {{
            { text = mirrored and "›" or "‹", width = target, height = Layout.buttonHeight(),
                enabled_func = function() return self.document:getPrevPage(self.page) > 0 end,
                callback = function() self:turn(-1) end },
            { text = self.return_label, height = Layout.buttonHeight(), font_bold = true,
                callback = function() self:onClose() end },
            { text = mirrored and "‹" or "›", width = target, height = Layout.buttonHeight(),
                enabled_func = function() return self.document:getNextPage(self.page) > 0 end,
                callback = function() self:turn(1) end },
        }},
        show_parent = self,
    }
    self.page_label = TextWidget:new{ text = "", face = Font:getFace("x_smallinfofont") }
    self.page_label_h = self.page_label:getSize().h
    self.image_height = self.dimen.h - self[1]:getSize().h - self.page_label_h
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
    if self.image then
        local w, h = self.image:getWidth(), self.image:getHeight()
        bb:blitFrom(self.image, x + math.floor((self.dimen.w - w) / 2),
            y + self.page_label_h + math.floor((self.image_height - h) / 2), 0, 0, w, h)
    elseif self.status then
        self.status:paintTo(bb, x + math.floor((self.dimen.w - self.status:getWidth()) / 2),
            y + self.page_label_h + math.floor((self.image_height - self.status:getSize().h) / 2))
    end
    self.page_label:paintTo(bb, x + math.floor((self.dimen.w - self.page_label:getWidth()) / 2), y)
    self[1]:paintTo(bb, x, y + self.page_label_h + self.image_height)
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
    self.page_label:setText(T(_("Page %1 of %2"), page, self.page_count))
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
    self.thumbnails:getPageThumbnail(page, self.dimen.w, self.image_height, batch, finish)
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
    if not self.image and not self.page_request and gesture.pos.y < self.page_label_h + self.image_height then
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
    self.page_label:free()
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

local function show(owner, reader, page, page_count, return_label)
    local view = Passage:new{
        thumbnails = reader.thumbnail, document = reader.document,
        page = page, page_count = page_count, return_label = return_label,
    }
    Ownership.show(owner, view, "_book_passage")
    view:loadPage(page)
end

package.loaded.kindle_vocab_passage = { pageFor = pageFor, show = show }
