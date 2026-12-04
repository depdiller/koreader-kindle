local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local IconButton = require("ui/widget/iconbutton")
local InputContainer = require("ui/widget/container/inputcontainer")
local lfs = require("libs/libkoreader-lfs")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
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

local function currentDocument(reader)
    if reader and reader == require("apps/reader/readerui").instance then
        local document = reader.document
        if document and document.file and lfs.attributes(document.file, "mode") == "file" then
            return document
        end
    end
end

local function tapBounds(zone, area)
    return Geom:new{
        x = area.x + area.w * zone.ratio_x, y = area.y + area.h * zone.ratio_y,
        w = area.w * zone.ratio_w, h = area.h * zone.ratio_h,
    }
end

function Passage:init()
    self.dimen = Screen:getSize()
    local target = Layout.target()
    self.border = Size.border.thin
    local gap = math.max(Size.padding.large, math.floor(target / 5))
    self.pager_top = self.dimen.h - target - gap
    local body = Geom:new{ x = 0, y = 0, w = self.dimen.w, h = self.pager_top }
    local inset = gap + self.border
    self.page_area = Geom:new{
        x = inset, y = body.y + inset, w = body.w - 2 * inset, h = body.h - 2 * inset,
    }

    local inverse = self.reader.view.inverse_reading_order
    local function arrow(icon, step)
        return Button:new{
            icon = icon, width = target, height = target,
            margin = 0, bordersize = 0, padding_v = 0, padding_h = 0,
            enabled_func = function() return self:neighbor(step) ~= nil end,
            callback = function() self:turn(step) end,
        }
    end
    local left_icon = BD.mirroredUILayout() and "chevron.right" or "chevron.left"
    local right_icon = BD.mirroredUILayout() and "chevron.left" or "chevron.right"
    local left = arrow(left_icon, inverse and 1 or -1)
    local right = arrow(right_icon, inverse and -1 or 1)
    self.previous_button = inverse and right or left
    self.next_button = inverse and left or right
    self.page_label = TextWidget:new{ text = "", face = Font:getFace("pgfont"), padding = 0 }
    local label_width = math.min(self.dimen.w - 4 * target - 2 * gap, 3 * target)
    self.page_label.max_width = label_width
    self.pager = CenterContainer:new{
        dimen = Geom:new{ w = self.dimen.w, h = target },
        HorizontalGroup:new{ align = "center", left,
            CenterContainer:new{ dimen = Geom:new{ w = label_width, h = target }, self.page_label },
            right,
        },
    }
    local glyph = Screen:scaleBySize(G_defaults:readSetting("DGENERIC_ICON_SIZE") * 0.6)
    local padding = math.floor((target - glyph) / 2)
    self.close_button = IconButton:new{
        icon = "close", width = glyph, height = glyph,
        padding_left = padding, padding_top = padding,
        padding_right = target - glyph - padding, padding_bottom = target - glyph - padding,
        allow_flash = false,
        callback = function() self:onClose() end,
    }
    self.close_x = BD.mirroredUILayout() and gap or self.dimen.w - target - gap
    self[1], self[2] = self.pager, self.close_button

    local forward, backward = self.reader.view:getTapZones()
    self.tap_forward, self.tap_backward = tapBounds(forward, body), tapBounds(backward, body)
    self.ges_events.Swipe = { GestureRange:new{ ges = "swipe", range = body } }
    self.ges_events.Tap = { GestureRange:new{ ges = "tap", range = body } }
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
            border, Blitbuffer.COLOR_DARK_GRAY)
    elseif self.status then
        self.status:paintTo(bb, math.floor(center_x - self.status:getWidth() / 2),
            math.floor(center_y - self.status:getSize().h / 2))
    end
    self.pager:paintTo(bb, x, y + self.pager_top)
    self.close_button:paintTo(bb, x + self.close_x, y + self.pager_top)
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

function Passage:display(page, tile)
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
    local available = currentDocument(self.reader) == self.document
    self.page_label:setText(available and T(_("Page %1"), page) or "")
    local status = not available and _("This passage is no longer available.")
        or not self.image and _("Unable to display page. Tap to retry.") or nil
    self:setStatus(status)
    UIManager:setDirty(self, "ui", self.dimen)
end

function Passage:loadPage(page)
    self:cancelPageRequest()
    self.page = page
    if currentDocument(self.reader) ~= self.document then
        self:display(page)
        return
    end
    if not self.image then
        self.page_label:setText(T(_("Page %1"), page))
        self:setStatus(_("Loading…"))
        UIManager:setDirty(self, "ui", self.dimen)
    end
    local batch = {}
    self.page_request = batch
    local function finish(tile)
        if self.page_request ~= batch then return end
        self:cancelPageRequest()
        self:display(page, currentDocument(self.reader) == self.document and tile or nil)
    end
    self.page_timeout = function() finish(nil) end
    UIManager:scheduleIn(15, self.page_timeout)
    self.thumbnails:getPageThumbnail(page, self.page_area.w, self.page_area.h, batch, finish)
end

function Passage:neighbor(direction)
    if currentDocument(self.reader) ~= self.document then return end
    local page = direction < 0 and self.document:getPrevPage(self.page) or self.document:getNextPage(self.page)
    if page >= 1 and page <= self.page_count and page ~= self.page then return page end
end

function Passage:turn(direction)
    if currentDocument(self.reader) ~= self.document then
        self:loadPage(self.page)
    else
        local page = self:neighbor(direction)
        if page then self:loadPage(page) end
    end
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
        local forward = (direction == "west") ~= (self.reader.view.inverse_reading_order == true)
        return self:turn(forward and 1 or -1)
    end
    return true
end

function Passage:onTap(_, gesture)
    if currentDocument(self.reader) ~= self.document or not (self.image or self.page_request) then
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
    local document = currentDocument(reader)
    local thumbnails = document and reader.thumbnail
    if not (position and thumbnails and thumbnails.thumbnails_requests) then return end
    local page = position
    if reader.rolling then
        if type(position) ~= "string" then return end
        local ok, valid = pcall(document.isXPointerInDocument, document, position)
        if not (ok and valid) then return end
        ok, page = pcall(document.getPageFromXPointer, document, position)
        if not ok then return end
    end
    local page_count = document:getPageCount()
    if type(page) == "number" and page >= 1 and page <= page_count and page % 1 == 0 then
        return page, page_count
    end
end

local function show(owner, reader, page, page_count)
    local view = Passage:new{
        reader = reader, thumbnails = reader.thumbnail, document = reader.document,
        split_spread = reader.rolling and reader.view.view_mode == "page"
            and reader.document:getVisiblePageNumberCount() == 2,
        page = page, page_count = page_count,
    }
    Ownership.show(owner, view, "_book_passage")
    view:loadPage(page)
end

package.loaded.kindle_vocab_passage = { pageFor = pageFor, show = show }
