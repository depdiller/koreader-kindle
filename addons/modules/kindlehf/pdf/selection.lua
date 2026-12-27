local Selection = {}

function Selection.bounds(pos0, pos1, page, boxes)
    local first_line = boxes and boxes[1]
    local last_line = boxes and boxes[#boxes]
    local first_word = first_line and first_line[1]
    local last_word = last_line and last_line[#last_line]
    if not first_word or not last_word then return end
    local start = page == pos0.page and { page = page, x = pos0.x, y = pos0.y }
        or { page = page, x = first_word.x0, y = first_word.y0 }
    local ends_at_page_bottom = page == pos0.page or page < pos1.page
    local finish = ends_at_page_bottom and { page = page, x = last_word.x1, y = last_word.y1 }
        or { page = page, x = pos1.x, y = pos1.y }
    return start, finish
end

function Selection.blankPage(page)
    -- Native extended highlights keep a slot even for pages without text.
    return {
        text = "",
        pboxes = {},
        pos0 = { page = page, x = 0, y = 0 },
        pos1 = { page = page, x = 0, y = 0 },
    }
end

-- A blank page has no quad. Only split the native operation when such a
-- page is present, leaving all other native actions and results untouched.
function Selection.visiblePages(item)
    if not item.ext then return end
    local blank = false
    for _, part in pairs(item.ext) do
        if part.pboxes and #part.pboxes == 0 then
            blank = true
            break
        end
    end
    if not blank then return end
    local visible = {}
    for page = item.pos0.page, item.pos1.page do
        local part = item.ext[page]
        if part and part.pboxes and #part.pboxes > 0 then
            visible[#visible + 1] = page
        end
    end
    return visible
end

return Selection
