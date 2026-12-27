-- Validate the entire saved range before the first write. Empty pages have
-- a geometry record but no markup. The batch borrows the saved rectangles.
return function(item)
    local placements = {}
    local first, last = item.pos0.page, item.pos1.page
    for page = first, last do
        local part = first == last and item or item.ext and item.ext[page]
        if not part or type(part.pboxes) ~= "table" then
            return nil, "Missing saved PDF note placement geometry on page " .. page
        end
        if #part.pboxes > 0 then
            placements[#placements + 1] = { page = page, pboxes = part.pboxes }
        end
    end
    return placements
end
