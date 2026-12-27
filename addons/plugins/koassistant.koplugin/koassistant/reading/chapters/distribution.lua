local Counts = {}

function Counts.new(chapters, has_toc)
    return {
        chapters = chapters,
        has_toc = has_toc,
        chapter_counts = {},
        max_count = 0,
        total_mentions = 0,
        scanned_count = 0,
        has_unread = false,
        spoiler_warned = false,
    }
end

-- A nil count is a hidden chapter. Zero is a scanned chapter without mentions.
function Counts.record(data, index, count)
    data.chapter_counts[index] = count
    data.total_mentions = data.total_mentions + count
    data.scanned_count = data.scanned_count + 1
    data.max_count = math.max(data.max_count, count)
end

function Counts.pending(data)
    for i, chapter in ipairs(data.chapters) do
        if (chapter.unread or chapter.out_of_scope) and data.chapter_counts[i] == nil then
            return true
        end
    end
    return false
end

function Counts.initialFocus(chapters, chapter_to_item)
    local first
    for i, chapter in ipairs(chapters) do
        if chapter.is_current and chapter_to_item[i] then return chapter_to_item[i] end
        if not chapter.out_of_scope then first = first or chapter_to_item[i] end
    end
    return first
end

--- Build an inline bar string for chapter distribution display
--- @param count number Mention count for this chapter
--- @param max_count number Maximum count across all chapters
--- @param bar_width number|nil Number of bar characters (default 8)
--- @return string e.g., "████░░░░  24"
function Counts.bar(count, max_count, bar_width, count_width)
    bar_width = bar_width or 8
    count_width = count_width or #tostring(max_count)
    local count_str = string.format("%" .. count_width .. "d", count)
    if max_count == 0 or count == 0 then
        return string.rep("\u{2591}", bar_width) .. "  " .. count_str
    end
    local filled = math.max(1, math.floor((count / max_count) * bar_width + 0.5))
    if filled > bar_width then filled = bar_width end
    local empty = bar_width - filled
    return string.rep("\u{2588}", filled)
        .. string.rep("\u{2591}", empty)
        .. "  " .. count_str
end

return Counts
