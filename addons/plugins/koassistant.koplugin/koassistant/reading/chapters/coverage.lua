local Coverage = {}

-- The section's own boundaries take precedence over book progress.
function Coverage.fromMetadata(metadata, total_pages)
    local page
    if total_pages and total_pages > 0 then
        if metadata.scope then
            page = math.min(metadata.scope.end_page, total_pages)
        elseif metadata.full_document then
            page = total_pages
        elseif metadata.progress_decimal then
            page = math.min(math.floor(metadata.progress_decimal * total_pages + 0.5), total_pages)
        end
    end
    local complete = metadata.scope and true or metadata.full_document == true
        or (metadata.progress_decimal and metadata.progress_decimal >= 0.995) or false
    return page, complete
end

function Coverage.gate(current_page, coverage_page, scope)
    if scope then return scope.end_page end
    return math.max(coverage_page or current_page, current_page)
end

-- Fall back to chunks of 5% or at least twenty pages when no TOC is usable.
local function chunkLength(total_pages)
    return math.max(20, math.floor(total_pages * 0.05))
end

function Coverage.range(current_page, total_pages)
    local chunk = chunkLength(total_pages)
    local first = math.floor((current_page - 1) / chunk) * chunk + 1
    return {
        start_page = first,
        end_page = math.min(first + chunk - 1, total_pages),
        depth = 0,
    }
end

-- Stop at the next section edge. The next call resumes at last + 1 so
-- an explicit reveal can still scan both hidden ends of a chapter.
function Coverage.segment(first, last, scope)
    if not scope then return last, false end
    if first < scope.start_page then return math.min(last, scope.start_page - 1), true end
    if first > scope.end_page then return last, true end
    return math.min(last, scope.end_page), false
end

function Coverage.ranges(current_page, total_pages, coverage_page, scope)
    local gate = Coverage.gate(current_page, coverage_page, scope)
    local chapters = {}
    local first = 1
    while first <= total_pages do
        local chapter = Coverage.range(first, total_pages)
        if scope then
            chapter.start_page = first
            chapter.end_page, chapter.out_of_scope = Coverage.segment(first, chapter.end_page, scope)
        end
        chapter.unread = not scope and first > gate
        chapter.is_current = not chapter.unread and not chapter.out_of_scope
            and current_page >= first and current_page <= chapter.end_page
        chapters[#chapters + 1] = chapter
        first = chapter.end_page + 1
    end
    return chapters
end

return Coverage
