local Device = require("device")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local fixture = ...
local pendingPageRequest = fixture.state.pendingPageRequest

local function withUnavailableSource(reader, action, replace)
    local file = reader.document.file
    local backup = file .. ".passage-test"
    assert(os.rename(file, backup))
    local ok, err = xpcall(function()
        if replace then
            local replacement = assert(io.open(file, "wb"))
            replacement:write("A different book at the saved path.")
            replacement:close()
        end
        action()
    end, debug.traceback)
    assert(os.rename(backup, file))
    assert(ok, err)
end

local function waitForPassage(view, on_ready, finish)
    local deadline = time.now() + time.s(12)
    local function step()
        if view.image and not pendingPageRequest(view) then
            local ok, err = xpcall(on_ready, debug.traceback)
            if not ok then finish(false, err) end
        elseif not pendingPageRequest(view) or time.now() >= deadline then
            finish(false, "The book passage did not render")
        else
            UIManager:scheduleIn(0.05, step)
        end
    end
    step()
end

local function previewHasHighlight(preview, box)
    local image = preview.image
    local screen = Device.screen
    local header = preview.document:getHeaderHeight()
    local scale_x = image:getWidth() / (preview.split_spread and screen:getWidth() / 2 or screen:getWidth())
    local scale_y = image:getHeight() / (screen:getHeight() - header)
    local left = math.ceil((box.x + 2) * scale_x)
    local right = math.floor((box.x + box.w - 2) * scale_x)
    local top = math.ceil((box.y - header + 2) * scale_y)
    local bottom = math.floor((box.y - header + box.h - 2) * scale_y)
    assert(left >= 0 and top >= 0 and right < image:getWidth() and bottom < image:getHeight())
    -- Ignore dark glyphs. A highlight shades most of the otherwise white pixels in the box.
    local gray, white = 0, 0
    for y = top, bottom do
        for x = left, right do
            local color = image:getPixel(x, y):getColor8().a
            if color >= 140 and color <= 210 then gray = gray + 1 end
            if color >= 245 then white = white + 1 end
        end
    end
    return gray > white
end

local function checkPreviewRanges(reader, source, quote_box, other_box, other, finish)
    local notes = require("vocab_notes")
    local JSON = require("json")
    local previews = require("kindle_vocab_passage")
    local function open()
        local start, available, range = notes.resolveSource({ source = JSON.encode(source) }, reader)
        assert(start and range)
        local page, count = previews.pageFor(reader, start)
        return previews.show(reader, reader, page, count, available, { range = range })
    end
    source[7] = nil -- legacy cards stored only the start and exact quote
    local legacy = open()
    waitForPassage(legacy, function()
        assert(previewHasHighlight(legacy, quote_box) and not previewHasHighlight(legacy, other_box),
            "Legacy card did not recover its exact source")
        legacy:onClose()
        source[3], source[4], source[7] = other.pos0, other.text, { other.pos0, other.pos1 }
        local alternate = open()
        waitForPassage(alternate, function()
            assert(not previewHasHighlight(alternate, quote_box) and previewHasHighlight(alternate, other_box),
                "A different source on the same book page hit the first card's thumbnail")
            alternate:onClose()
            finish(true)
        end, finish)
    end, finish)
end

return {
    withUnavailableSource = withUnavailableSource,
    waitForPassage = waitForPassage,
    previewHasHighlight = previewHasHighlight,
    checkPreviewRanges = checkPreviewRanges,
}
