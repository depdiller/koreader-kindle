local BD = require("ui/bidi")
local DataStorage = require("datastorage")
local ReaderView = require("apps/reader/modules/readerview")
local UIManager = require("ui/uimanager")
local Layout = require("kindle_action_layout")
local Ownership = require("kindle_dialog_ownership")

local modules = DataStorage:getDataDir() .. "/patches/kindlehf/"
local Preview = dofile(modules .. "ui/page-preview.lua")
local SourceThumbnails = dofile(modules .. "ui/source-thumbnails.lua")
local Passage = dofile(modules .. "vocabulary/passage-view.lua")
local installNavigation = dofile(modules .. "vocabulary/passage.lua")

local function currentDocument(reader)
    if reader and reader == require("apps/reader/readerui").instance then
        return reader.document
    end
end

function Passage:sourceAvailable()
    return currentDocument(self.reader) == self.document and self.source_matches()
end

local function request(self, page, batch, finish)
    local area = self.page_area
    if self.vocab_source then
        local range = Preview.rangeOnPage(page, self.source_first_page, self.source_last_page, self.source_range)
        SourceThumbnails.request(self.thumbnails, page, area.w, area.h, batch, range, finish)
    else
        self.thumbnails:getPageThumbnail(page, area.w, area.h, batch, finish)
    end
end

installNavigation(Passage, {
    active = Ownership.isActive,
    request = request,
    waitForVSync = function() UIManager:waitForVSync() end,
    neighbor = function(self, direction)
        local getNeighbor = direction < 0 and self.document.getPrevPage or self.document.getNextPage
        return Preview.neighbor(self.page, getNeighbor(self.document, self.page), self.page_count)
    end,
})

-- A device's SetRotationMode can stop at the modal preview. ReaderView calls
-- rotate only after changing the screen, before requesting its full refresh.
local rotate = ReaderView.rotate
function ReaderView:rotate(...)
    local stale = {}
    for widget in UIManager:topdown_widgets_iter() do
        if getmetatable(widget) == Passage and widget.reader == self.ui and widget:viewportChanged() then
            stale[#stale + 1] = widget
        end
    end
    -- Closing a window may remove other widgets from the stack.
    for _, widget in ipairs(stale) do widget:onClose() end
    return rotate(self, ...)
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
        requests = Preview.newRequests(reader.thumbnail, UIManager),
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
