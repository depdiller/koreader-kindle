local Device = require("device")
local JSON = require("json")
local ReaderThumbnail = require("apps/reader/modules/readerthumbnail")
local util = require("util")

local Screen = Device.screen
local SourceThumbnails = {}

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

function SourceThumbnails.install()
    local startTileGeneration = ReaderThumbnail.startTileGeneration
    if ReaderThumbnail._kindlehf_source_generation == startTileGeneration then return end
    function ReaderThumbnail:startTileGeneration(request)
        if not request.vocab_preview then return startTileGeneration(self, request) end
        -- Reuse the stock subprocess, tile scaling, and request cleanup.
        return startTileGeneration(setmetatable({
            _getPageImage = getSourcePageImage,
            source_range = request.source_range,
        }, { __index = self }), request)
    end
    ReaderThumbnail._kindlehf_source_generation = ReaderThumbnail.startTileGeneration
end

local function sourceKey(range)
    if not range then return "" end
    local first, last = range[1], range[2]
    if type(first) == "table" then
        return JSON.encode({first.page, first.x, first.y, last.page, last.x, last.y})
    end
    return JSON.encode({first, last or range.quote})
end

function SourceThumbnails.request(thumbnails, page, width, height, batch, range, callback)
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

return SourceThumbnails
