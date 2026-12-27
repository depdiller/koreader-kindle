local Schema = require("koassistant.reading.parser.schema")

local Merge = {}

--- Categories where items use descriptive phrases as names (not stable identifiers).
--- These use pure append during merge instead of name-based matching.
local APPEND_CATEGORIES = {
    timeline = true,
    argument_development = true,
}

--- Merge array category items by name matching (case-insensitive).
--- Matching items are replaced in-place; new items are appended.
--- @param old_items table Existing items array (mutated)
--- @param new_items table New items to merge in
--- @return table old_items The merged array
local function mergeArrayCategory(old_items, new_items)
    local lookup = {}
    for i, item in ipairs(old_items) do
        local name = Schema.searchName(item)
        if name then
            lookup[name:lower()] = i
        end
    end
    for _idx, new_item in ipairs(new_items) do
        local name = Schema.searchName(new_item)
        local idx = name and lookup[name:lower()]
        if idx then
            old_items[idx] = new_item
        else
            old_items[#old_items + 1] = new_item
        end
    end
    return old_items
end

--- Append new items to old items without deduplication.
--- Used for timeline/argument_development where names are full sentences.
--- @param old_items table Existing items array (mutated)
--- @param new_items table New items to append
--- @return table old_items The extended array
local function appendCategory(old_items, new_items)
    for _idx, item in ipairs(new_items) do
        old_items[#old_items + 1] = item
    end
    return old_items
end

--- Merge partial X-Ray update into existing data.
--- The AI outputs only new/changed entries; this merges them into the full dataset.
--- @param old_data table Complete existing X-Ray data (mutated in place)
--- @param new_data table Partial update from AI
--- @return table old_data The merged result
function Merge.merge(old_data, new_data)
    if not new_data or type(new_data) ~= "table" then return old_data end
    if not old_data or type(old_data) ~= "table" then return new_data end

    old_data.type = old_data.type or new_data.type

    local keys
    if Schema.isAcademic(old_data) then
        keys = Schema.academic
    elseif Schema.isFiction(old_data) then
        keys = Schema.fiction
    else
        keys = Schema.nonfiction
    end
    for _idx, key in ipairs(keys) do
        if new_data[key] ~= nil then
            if Schema.singleton[key] then
                old_data[key] = new_data[key]
            elseif APPEND_CATEGORIES[key] then
                if type(new_data[key]) == "table" and #new_data[key] > 0 then
                    old_data[key] = appendCategory(old_data[key] or {}, new_data[key])
                end
            else
                if type(new_data[key]) == "table" then
                    old_data[key] = mergeArrayCategory(old_data[key] or {}, new_data[key])
                end
            end
        end
    end

    return old_data
end

return Merge
