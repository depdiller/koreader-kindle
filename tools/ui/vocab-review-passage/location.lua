local Device = require("device")
local Geom = require("ui/geometry")

local review = ...
local await = review.await
local center = review.center
local top = review.top

local function locateWord(reader, label, page, index)
    if reader.paging then
        local native = reader.document:getTextBoxes(page)[1][index or 1]
        local box = reader.view:pageToScreenTransform(page, Geom:new{
            x = native.x0, y = native.y0, w = native.x1 - native.x0, h = native.y1 - native.y0,
        })
        return center(assert(box, "PDF word is outside the page"))
    end
    for y = 16, math.floor(Device.screen:getHeight() * 0.65), 8 do
        for x = 16, Device.screen:getWidth() - 16, 8 do
            local point = Geom:new{ x = x, y = y }
            local hit = reader.document:getWordFromPosition(point, true)
            if hit and hit.word == label then return point end
        end
    end
    error("Could not locate EPUB word " .. label)
end

local function position(reader)
    return {
        page = reader.paging and reader.paging.current_page or reader.rolling.current_page,
        xpointer = reader.rolling and reader.rolling.xpointer or "",
        history = #reader.link.location_stack,
    }
end

local function samePosition(a, b)
    return a.page == b.page and a.xpointer == b.xpointer and a.history == b.history
end

local function rangePart(pos)
    if type(pos) == "table" then return { pos.page, pos.x, pos.y } end
    assert(type(pos) == "string")
    return pos
end

local function signature(selected)
    return { selected.text, rangePart(selected.pos0), rangePart(selected.pos1) }
end

local function sameRange(a, b)
    for i = 1, 3 do
        if type(a[i]) == "table" then
            for coordinate = 1, 3 do
                if math.abs(a[i][coordinate] - b[i][coordinate]) > 1e-8 then return false end
            end
        elseif a[i] ~= b[i] then
            return false
        end
    end
    return true
end

local function waitForPassage(view)
    await(function()
        local pending = view.requests and view.requests.pending or view.page_request
        return view.image and not pending
    end, "Rendered source page")
end

local function saveImage(view, output, label)
    view.image:writePNG(output .. "/" .. label .. ".png")
end

local function detailCard(word, owner, reader, quote)
    assert(require("vocab_card")(word, owner, reader))
    local card = top()
    assert(card.title == word)
    assert(card.quote == "Before 【" .. quote .. "】 after", tostring(card.quote))
    return card
end

local function withMissing(path, replace, action)
    local backup = path .. ".source"
    assert(os.rename(path, backup))
    local ok, err = pcall(function()
        if replace then
            local file = assert(io.open(path, "wb"))
            file:write("A different book at the saved path.")
            file:close()
        end
        action()
    end)
    assert(os.rename(backup, path))
    assert(ok, err)
end

return {
    locateWord = locateWord,
    position = position,
    samePosition = samePosition,
    rangePart = rangePart,
    signature = signature,
    sameRange = sameRange,
    waitForPassage = waitForPassage,
    saveImage = saveImage,
    detailCard = detailCard,
    withMissing = withMissing,
}
