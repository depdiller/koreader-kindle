local Coverage = require("koassistant.reading.chapters.coverage")

local Chapters = {}

function Chapters.describe(effective_toc, current_page)
    local max_depth = 0
    local depth_counts = {}
    local depth_titles = {}
    for _idx, entry in ipairs(effective_toc) do
        local d = entry.depth or 1
        if d > max_depth then max_depth = d end
        depth_counts[d] = (depth_counts[d] or 0) + 1
        if entry.page and entry.page <= current_page then
            depth_titles[d] = entry.title or ""
        end
    end

    return {
        has_toc = true,
        max_depth = max_depth,
        entry_count = #effective_toc,
        depth_counts = depth_counts,
        depth_titles = depth_titles,
    }
end

function Chapters.current(effective_toc, current_page, total_pages, target_depth)
    local toc_info = Chapters.describe(effective_toc, current_page)
    -- Filter entries to target_depth (or use all if nil)
    local filtered = {}
    for _idx, entry in ipairs(effective_toc) do
        local d = entry.depth or 1
        if not target_depth or d == target_depth then
            table.insert(filtered, entry)
        end
    end

    if #filtered == 0 then return nil, toc_info end

    -- Find last filtered entry where entry.page <= current_page
    local match_idx
    for i, entry in ipairs(filtered) do
        if entry.page and entry.page <= current_page then
            match_idx = i
        end
    end

    if not match_idx then return nil, toc_info end

    local matched = filtered[match_idx]
    local end_page
    if filtered[match_idx + 1] and filtered[match_idx + 1].page then
        end_page = filtered[match_idx + 1].page - 1
    else
        end_page = total_pages
    end

    return {
        title = matched.title or "",
        start_page = matched.page,
        end_page = end_page,
        depth = matched.depth or 1,
    }, toc_info
end

-- Keep shallow leaves when the book mixes chapters with and without sections.
local function atDepth(effective_toc, depth)
    local filtered = {}
    local current_parent_title = nil
    for i, entry in ipairs(effective_toc) do
        local d = entry.depth or 1
        if d == depth then
            entry._parent_title = current_parent_title
            table.insert(filtered, entry)
        elseif d < depth then
            -- Check if this entry has any descendants at the target depth
            local has_children_at_depth = false
            for j = i + 1, #effective_toc do
                local child_depth = effective_toc[j].depth or 1
                if child_depth <= d then break end  -- Past this entry's subtree
                if child_depth == depth then
                    has_children_at_depth = true
                    break
                end
            end
            if not has_children_at_depth then
                -- Check if next entry is a child (any depth deeper)
                local next_entry = effective_toc[i + 1]
                local has_any_children = next_entry and (next_entry.depth or 1) > d
                if has_any_children then
                    current_parent_title = entry.title or ""
                else
                    if current_parent_title and d > 1 then
                        entry._parent_title = current_parent_title
                    else
                        current_parent_title = nil
                    end
                    table.insert(filtered, entry)
                end
            else
                current_parent_title = entry.title or ""
            end
        end
    end
    return filtered
end

function Chapters.all(effective_toc, current_page, total_pages, target_depth, coverage_page, scope)
    -- Chapters beyond this are marked unread (dimmed + spoiler warning)
    -- For section X-Rays: scope.end_page replaces coverage_page
    local gate_page = Coverage.gate(current_page, coverage_page, scope)
    local toc_info = Chapters.describe(effective_toc, current_page)
    local filtered = atDepth(effective_toc, target_depth or toc_info.max_depth)
    if #filtered == 0 then return nil, toc_info end

    -- Build chapter array with boundaries
    -- Chapters past reading position are included but marked unread (for grayed-out display)
    local chapters = {}
    for i, entry in ipairs(filtered) do
        if not entry.page then goto continue end

        local end_page
        if filtered[i + 1] and filtered[i + 1].page then
            end_page = filtered[i + 1].page - 1
        else
            end_page = total_pages
        end
        -- Skip ghost entries (pointers/markers sharing a page with a real chapter,
        -- e.g., Juz markers in Quran TOC) — end_page < start_page means no content
        if end_page < entry.page then goto continue end
        local first = entry.page
        while first <= end_page do
            local last, outside = Coverage.segment(first, end_page, scope)
            local unread = not scope and first > gate_page
            table.insert(chapters, {
                title = entry.title or "",
                start_page = first,
                end_page = last,
                depth = entry.depth or 1,
                is_current = not outside and not unread and current_page >= first and current_page <= last,
                unread = unread,
                out_of_scope = outside,
                partial = first ~= entry.page or last ~= end_page,
                parent_title = entry._parent_title,
            })
            first = last + 1
        end
        ::continue::
    end

    return chapters, toc_info
end

return Chapters
