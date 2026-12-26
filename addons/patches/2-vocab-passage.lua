local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local DataStorage = require("datastorage")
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
local Ownership = require("kindle_dialog_ownership")
local _ = require("gettext")
local T = require("ffi/util").template
local Screen = Device.screen
local modules = DataStorage:getDataDir() .. "/patches/kindlehf/ui/"
local Preview = dofile(modules .. "page-preview.lua")
local SourceThumbnails = dofile(modules .. "source-thumbnails.lua")

local Passage = InputContainer:extend{
    modal = true,
    covers_fullscreen = true,
    stop_events_propagation = true,
}

local function currentDocument(reader)
    if reader and reader == require("apps/reader/readerui").instance then
        return reader.document
    end
end

local function tapBounds(zone, area)
    return Geom:new{
        x = area.x + area.w * zone.ratio_x, y = area.y + area.h * zone.ratio_y,
        w = area.w * zone.ratio_w, h = area.h * zone.ratio_h,
    }
end

function Passage:init()
    self.requests = Preview.newRequests(self.thumbnails, UIManager)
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

function Passage:viewportChanged()
    return self.dimen.w ~= Screen:getWidth() or self.dimen.h ~= Screen:getHeight()
        or self.rotation ~= Screen:getRotationMode()
end

-- Rotation is broadcast from the top of the window stack. Detach before
-- ReaderView lays out the new page, so its full refresh contains that page.
-- Keep the paint-time fallback for resizes without a rotation event.
function Passage:onSetRotationMode(mode)
    if mode ~= nil and mode ~= self.rotation then self:onClose() end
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

function Passage:sourceAvailable()
    return currentDocument(self.reader) == self.document and self.source_matches()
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

function Passage:loadPage(page)
    if not Ownership.isActive(self) then return true end
    if self:viewportChanged() then return self:onClose() end
    self.requests:cancel()
    self.page = page
    if not self:sourceAvailable() then
        self:display(page, nil, false)
        return
    end
    -- Keep the page, its number and the arrow styling together until a new
    -- frame arrives. The input handlers still step from the latest request.
    if not self.image then
        self:updateArrows(true)
        self.page_label:setText(T(_("Page %1"), page))
        self:setStatus(_("Loading…"))
        UIManager:setDirty(self, "ui", self.page_refresh_region)
    end
    local area = self.page_area
    self.requests:start(function(batch, finish)
        if self.vocab_source then
            local range = Preview.rangeOnPage(page, self.source_first_page, self.source_last_page, self.source_range)
            SourceThumbnails.request(self.thumbnails, page, area.w, area.h, batch, range, finish)
        else
            self.thumbnails:getPageThumbnail(page, area.w, area.h, batch, finish)
        end
    end, function(tile, async)
        if self:viewportChanged() then return self:onClose() end
        if async and not self.image then UIManager:waitForVSync() end
        local available = self:sourceAvailable()
        self:display(page, available and tile or nil, available)
    end)
end

function Passage:neighbor(direction)
    local getNeighbor = direction < 0 and self.document.getPrevPage or self.document.getNextPage
    return Preview.neighbor(self.page, getNeighbor(self.document, self.page), self.page_count)
end

function Passage:turn(direction)
    if not Ownership.isActive(self) then return true end
    if self:viewportChanged() then return self:onClose() end
    if not self:sourceAvailable() then
        self.requests:cancel()
        self:display(self.page, nil, false)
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
    local direction = BD.flipDirectionIfMirroredUILayout(gesture.direction)
    if direction == "west" or direction == "east" then
        local forward = (direction == "west") ~= (self.reader.view.inverse_reading_order == true)
        return self:turn(forward and 1 or -1)
    end
    return true
end

function Passage:onTap(_, gesture)
    if not Ownership.isActive(self) then return true end
    if not self:sourceAvailable() or not (self.image or self.requests.pending) then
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

function Passage:onCloseWidget()
    self.requests:cancel()
    if self.image then
        self.image:free()
        self.image = nil
    end
    self:setStatus(nil)
    self:free()
    -- Resolve the extent after the reader has applied any pending rotation.
    UIManager:setDirty(nil, function() return "ui", Screen:getSize() end)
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
    page = Preview.pageNumber(page, page_count)
    if page then return page, page_count end
end

local function show(owner, reader, page, page_count, source_matches, vocab_source)
    local range = vocab_source and vocab_source.range
    local last = range and range[2]
    local last_page = type(last) == "table" and last.page or pageFor(reader, last)
    local view = Passage:new{
        reader = reader, thumbnails = reader.thumbnail, document = reader.document,
        split_spread = reader.rolling and reader.view.view_mode == "page"
            and reader.document:getVisiblePageNumberCount() == 2,
        page = page, page_count = page_count, source_matches = source_matches,
        vocab_source = vocab_source ~= nil, on_source_lost = vocab_source and vocab_source.on_lost,
        source_first_page = page, source_last_page = last_page or page, source_range = range,
    }
    Layout.dismissOnViewportChange(view)
    Ownership.show(owner, view, "_book_passage")
    view:loadPage(page)
    return view
end

SourceThumbnails.install()
package.loaded.kindle_vocab_passage = { pageFor = pageFor, show = show }
