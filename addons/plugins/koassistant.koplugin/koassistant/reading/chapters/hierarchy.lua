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
        local is_unread = entry.page > gate_page
        -- Section scope: a chapter is out_of_scope if it doesn't overlap with the scope
        -- Overlap check: parent chapters that contain the scope stay in-scope (start before, end after)
        local is_out_of_scope = false
        if scope then
            is_out_of_scope = entry.page > scope.end_page or end_page < scope.start_page
            is_unread = false
        end
        local is_current = false
        if scope then
            is_current = current_page >= entry.page and current_page <= end_page
                and current_page >= scope.start_page and current_page <= scope.end_page
        else
            is_current = not is_unread and current_page >= entry.page and current_page <= end_page
        end
        table.insert(entries, {
            title = entry.title or "",
            start_page = entry.page,
            end_page = end_page,
            depth = d,
            is_current = is_current,
            unread = is_unread,
            out_of_scope = is_out_of_scope,
        })
        ::continue::
    end

    return entries, max_depth
end

return hierarchy
