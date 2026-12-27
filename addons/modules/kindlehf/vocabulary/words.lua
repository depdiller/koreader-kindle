local Words = {}

-- A draft only replaces the applied search after a successful read with matches.
-- Clearing a search can legitimately lead to an empty list.
function Words.search(applied, draft, getWords)
    if draft == "" then draft = nil end
    if draft == applied then return "unchanged" end
    local items, problem = getWords(draft)
    if not items then return nil, problem end
    if draft and #items == 0 then return "no_matches" end
    return "applied", { query = draft, items = items, page = 1, selected = {} }
end

-- Refresh the counts even when the visible rows are cached. A reload invalidates
-- rows, but keeps selection across pages for IDs still in the filtered result.
function Words.load(list, summary, getWords)
    local counts = summary()
    if not list.items then
        list.items = getWords(list.query)
        if list.items then
            local selected = {}
            for _, item in ipairs(list.items) do
                if list.selected[item.id] then selected[item.id] = true end
            end
            list.selected = selected
        end
    end
    if list.query and list.items and #list.items == 0 then
        -- A filter or deletion removed the last match. Retry the full list if
        -- the fallback read fails, without restoring a now-obsolete query.
        list.query, list.page, list.selected = nil, 1, {}
        list.items = getWords(nil)
    end
    if not counts or not list.items then return "error" end
    if #list.items == 0 then return counts.count == 0 and "empty" or "filtered" end
    return "ready", counts.due
end

function Words.due(item, now)
    return item.due_time and item.due_time <= now
end

function Words.selectionCount(selected)
    local count = 0
    for _ in pairs(selected) do count = count + 1 end
    return count
end

function Words.toggle(selected, id)
    if selected[id] then selected[id] = nil else selected[id] = true end
end

-- Freeze the IDs at confirmation time. Two equal spellings are independent.
function Words.selectedIds(selected)
    local ids = {}
    for id in pairs(selected) do ids[#ids + 1] = id end
    return ids
end

function Words.pageRange(count, capacity, requested)
    local pages = math.max(1, math.ceil(count / capacity))
    local page = math.max(1, math.min(pages, requested))
    local first = (page - 1) * capacity + 1
    return pages, page, first, math.min(first + capacity - 1, count)
end

function Words.step(page, pages, direction)
    return (page - 1 + direction) % pages + 1
end

-- Input is already mirrored by the host. Diagonals keep their system action.
function Words.navigation(mode, direction)
    if direction == "northwest" or direction == "northeast"
            or direction == "southwest" or direction == "southeast" then
        return "system"
    end
    if direction == "south" or direction == "back" then
        return mode == "list" and "close" or "words"
    end
    if mode == "list" then
        if direction == "west" then return "next" end
        if direction == "east" then return "previous" end
    end
    return "consume"
end

return Words
