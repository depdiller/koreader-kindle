-- Identity survives list edits while a dialog is open. The displayed row
-- in the bookmarks menu, however, is a copy of the annotation.
local Annotations = {}

function Annotations.indexOf(items, item, hint)
    if hint and items[hint] == item then return hint end
    for i, current in ipairs(items) do
        if current == item then return i end
    end
end

function Annotations.allNoted(annotations, indices)
    if #indices < 2 then return false end
    for _, index in ipairs(indices) do
        if not annotations[index].note then return false end
    end
    return true
end

function Annotations.previewPosition(item, paging, rolling)
    local position = item.page
    if paging and type(item.pos0) == "table" then
        position = item.pos0.page or position
    elseif rolling and type(position) ~= "string" then
        position = item.pos0
    end
    return position
end

-- Keep the order of the original selection, even if the live list was
-- reordered. A removed target leaves a hole, so carry the original count.
function Annotations.navigate(annotations, targets, total, nav_idx, step)
    local positions, indices, destination = {}, {}
    for i, annotation in ipairs(annotations) do positions[annotation] = i end
    local target
    for offset = 1, total do
        local candidate = targets[(nav_idx - 1 + step * offset) % total + 1]
        if positions[candidate] and candidate.note then
            target = candidate
            break
        end
    end
    for i = 1, total do
        local candidate = targets[i]
        if positions[candidate] and candidate.note then
            indices[#indices + 1] = positions[candidate]
            if candidate == target then destination = #indices end
        end
    end
    return indices, destination
end

local function sameBookmarkAnnotation(item, annotation, matchesPosition)
    return annotation and item.drawer == annotation.drawer and item.color == annotation.color
        and item.note == annotation.note and item.text_orig == (annotation.text or "")
        and matchesPosition(item, annotation)
end

function Annotations.match(row, annotations, matchesPosition, preferred, assigned)
    local target = annotations[preferred]
    if sameBookmarkAnnotation(row, target, matchesPosition) and not (assigned and assigned[target]) then
        return preferred
    end
    for index, annotation in ipairs(annotations) do
        if not (assigned and assigned[annotation]) and sameBookmarkAnnotation(row, annotation, matchesPosition) then
            return index
        end
    end
end

-- Bulk removal visits the selected menu rows in order. Resolve duplicates
-- before the first deletion shifts any index.
function Annotations.snapshot(rows, annotations, matchesPosition, preferred)
    local targets, assigned = {}, {}
    for _, row in ipairs(rows) do
        if row.dim and row.note then
            local index = Annotations.match(row, annotations, matchesPosition, preferred(row), assigned)
            local target = annotations[index]
            if target then
                targets[row] = target
                assigned[target] = true
            end
        end
    end
    return targets
end

return Annotations
