local Coverage = require("koassistant.reading.chapters.coverage")

-- A parent spans its entire subtree, until the next peer or ancestor.
local function hierarchy(effective_toc, current_page, total_pages, coverage_page, scope)
    local gate_page = Coverage.gate(current_page, coverage_page, scope)

    local max_depth = 0
    for _idx, entry in ipairs(effective_toc) do
        local d = entry.depth or 1
        if d > max_depth then max_depth = d end
    end

    -- Build entries with end_page scoped to same-or-shallower next sibling
    local entries = {}
    for i, entry in ipairs(effective_toc) do
        if not entry.page then goto continue end
        local d = entry.depth or 1
        -- end_page = page before next entry at same or shallower depth
        local end_page = total_pages
        for j = i + 1, #effective_toc do
            local next_d = effective_toc[j].depth or 1
            if next_d <= d and effective_toc[j].page then
                end_page = effective_toc[j].page - 1
                break
            end
        end
        -- Keep one node per TOC entry. Only the overlap is selectable without
        -- consent, even for an ancestor that spans the whole section.
        local start_page = entry.page
        if scope and start_page < scope.start_page and end_page >= scope.start_page then
            start_page = scope.start_page
        end
        local last, outside = Coverage.segment(start_page, end_page, scope)
        local unread = not scope and start_page > gate_page
        table.insert(entries, {
            title = entry.title or "",
            start_page = start_page,
            end_page = last,
            depth = d,
            is_current = not outside and not unread and current_page >= start_page and current_page <= last,
            unread = unread,
            out_of_scope = outside,
        })
        ::continue::
    end

    return entries, max_depth
end

return hierarchy
