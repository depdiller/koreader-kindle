local Selection = {}

--- Check if an entry matches a filter
--- @param entry table Book entry with status and progress fields
--- @param filter_id string Filter identifier
--- @return boolean
local function matchesFilter(entry, filter_id)
    if filter_id == "all" then return true end
    if filter_id == "reading" then return entry.status == "reading" end
    if filter_id == "on_hold" then return entry.status == "abandoned" end
    if filter_id == "finished" then return entry.status == "complete" end
    if filter_id == "finished_75" then
        return entry.status == "complete" or (entry.progress and entry.progress >= 0.75)
    end
    return true
end

--- Count selected entries in a hash table
--- @param selected table Hash of selected file paths
--- @return number count
function Selection.count(selected)
    local n = 0
    for _ in pairs(selected) do n = n + 1 end
    return n
end

local function matchesSearch(entry, query)
    if not query then return true end
    local title = entry.title and entry.title:lower() or ""
    local author = entry.author and entry.author:lower() or ""
    return title:find(query, 1, true) or author:find(query, 1, true)
end

function Selection.filter(entries, filter_id, query)
    local filtered = {}
    for _, entry in ipairs(entries) do
        if matchesFilter(entry, filter_id) and matchesSearch(entry, query) then
            filtered[#filtered + 1] = entry
        end
    end
    return filtered
end

function Selection.counts(entries, query, filters)
    local counts = {}
    for _, filter in ipairs(filters) do counts[filter.id] = 0 end
    for _, entry in ipairs(entries) do
        if matchesSearch(entry, query) then
            for _, filter in ipairs(filters) do
                if matchesFilter(entry, filter.id) then
                    counts[filter.id] = counts[filter.id] + 1
                end
            end
        end
    end
    return counts
end

function Selection.toggle(selected, file)
    if selected[file] then
        selected[file] = nil
    else
        selected[file] = true
    end
end

return Selection
