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
local JSON = require("json")
local ReaderThumbnail = require("apps/reader/modules/readerthumbnail")
local InputContainer = require("ui/widget/container/inputcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Layout = require("kindle_action_layout")
local Ownership = require("kindle_dialog_ownership")
local _ = require("gettext")
local T = require("ffi/util").template
local util = require("util")
local Screen = Device.screen
local Preview = dofile(DataStorage:getDataDir() .. "/patches/kindlehf/ui/page-preview.lua")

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

-- Older EPUB cards kept only the start. Walk forward from that exact
-- occurrence and accept an end only when the text matches the saved quote.
local function recoverEnd(document, start, quote)
    local expected = util.cleanupSelectedText(quote):gsub("%s+", " ")
    if expected == "" then return end
    local function matches(pos)
        local text = pos and document:getTextFromXPointers(start, pos, false)
        return text and util.cleanupSelectedText(text):gsub("%s+", " ") == expected
    end
    local word_end = document:getNextVisibleWordEnd(start)
    if matches(word_end) then return word_end end
    local _, characters = expected:gsub("[^\128-\191]", "")
    -- Legacy quotes may have collapsed whitespace. Bound recovery work per tile.
    if characters > 1024 then return end
    local pos = start
    for i = 1, characters + 32 do
        local next_pos = document:getNextVisibleChar(pos)
        if not next_pos or next_pos == pos then break end
        pos = next_pos
        if i >= characters and matches(pos) then return pos end
    end
end

local function getSourcePageImage(thumbnails, page)
    -- Only the thumbnail subprocess touches this state. The live reader and
    -- the regular Page Browser still render their own annotations and selection.
    local reader = thumbnails.ui
    local view, document = reader.view, reader.document
    local range = thumbnails.source_range
    local annotation
    if reader.rolling then document:clearSelection() end
    if range then
        local start, finish = range[1], range[2]
        if reader.rolling then
            finish = finish or recoverEnd(document, start, range.quote)
        elseif start.page ~= finish.page then
            -- A paged preview renders one native page. Reuse the stock
            -- coordinates for the portion of a multi-page selection on it.
            document.configurable.text_wrap = 0
            local boxes = document:getTextBoxes(page)
            if boxes and boxes[1] and boxes[1][1] and boxes[#boxes][1] then
                local part = reader.highlight:getExtendedHighlightPage(start, finish, page)
                start, finish = part.pos0, part.pos1
            else
                finish = nil
            end
        end
        if start and finish then annotation = { pos0 = start, pos1 = finish, drawer = "lighten" } end
    end
    reader.annotation.annotations = annotation and { annotation } or {}
    view.highlight_visible = annotation ~= nil
    view.highlight.page_boxes = {}
    view.highlight.temp, view.highlight.indicator = nil, nil
    view.dogear_visible = false
    reader.bookmark.onPageUpdate = function() end
    return ReaderThumbnail._getPageImage(thumbnails, page)
end

local startTileGeneration = ReaderThumbnail.startTileGeneration
function ReaderThumbnail:startTileGeneration(request)
    if not request.vocab_preview then return startTileGeneration(self, request) end
    -- Reuse the stock subprocess, tile scaling, and request cleanup. The proxy
    -- overrides only the image generator for this request.
    return startTileGeneration(setmetatable({
        _getPageImage = getSourcePageImage,
        source_range = request.source_range,
    }, { __index = self }), request)
end

local function sourceKey(range)
    if not range then return "" end
    local first, last = range[1], range[2]
    if type(first) == "table" then
        return JSON.encode({first.page, first.x, first.y, last.page, last.x, last.y})
    end
    return JSON.encode({first, last or range.quote})
end

local function requestSourcePage(thumbnails, page, width, height, batch, range, callback)
    thumbnails:setupCache()
    local document = thumbnails.ui.document
    local night_mode = thumbnails.ui.rolling and Screen.night_mode and document.configurable.nightmode_images == 1
    local source = sourceKey(range)
    local hash = ("p%d-vocab-w%d_h%d%s:%s"):format(page, width, height, night_mode and "_nm" or "", source)
    local tile = thumbnails.tile_cache and thumbnails.tile_cache:check(hash)
    if tile then return callback(tile, batch, false) end
    -- Match the ReaderThumbnail queue contract, keeping source keys separate
    -- from ordinary thumbnails and from other ranges on the same page.
    thumbnails.thumbnails_requests[batch] = {{
        batch_id = batch, hash = hash, page = page, width = width, height = height,
        when_generated_callback = callback, vocab_preview = true, source_range = range,
    }}
    thumbnails._ensureTileGeneration_action(true)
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
    if self:viewportChanged() then return self:onClose() end
    self:cancelPageRequest()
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
    local batch = {}
    self.page_request = batch
    local function finish(tile, _, async)
        if self.page_request ~= batch then return end
        self:cancelPageRequest()
        if self:viewportChanged() then return self:onClose() end
        if async and not self.image then
            UIManager:waitForVSync()
        end
        local available = self:sourceAvailable()
        self:display(page, available and tile or nil, available)
    end
    self.page_timeout = function() finish(nil) end
    UIManager:scheduleIn(15, self.page_timeout)
    local area = self.page_area
    if self.vocab_source then
        local range = Preview.rangeOnPage(page, self.source_first_page, self.source_last_page, self.source_range)
        requestSourcePage(self.thumbnails, page, area.w, area.h, batch, range, finish)
    else
        self.thumbnails:getPageThumbnail(page, area.w, area.h, batch, finish)
    end
end

function Passage:neighbor(direction)
    local getNeighbor = direction < 0 and self.document.getPrevPage or self.document.getNextPage
    return Preview.neighbor(self.page, getNeighbor(self.document, self.page), self.page_count)
end

function Passage:turn(direction)
    if self:viewportChanged() then return self:onClose() end
    if not self:sourceAvailable() then
        self:cancelPageRequest()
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
    if not self:sourceAvailable() or not (self.image or self.page_request) then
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
    self:cancelPageRequest()
    if self.image then
        self.image:free()
        self.image = nil
    end
    self:setStatus(nil)
    self:free()
    UIManager:setDirty(nil, "ui", Screen:getSize())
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

package.loaded.kindle_vocab_passage = { pageFor = pageFor, show = show }
