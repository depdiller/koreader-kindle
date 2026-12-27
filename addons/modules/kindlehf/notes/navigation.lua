-- The selection belongs to this viewer. Resolve every action against the
-- live annotations, including callbacks invoked after the editor closes.
return function(rules, ports, indices, position)
    local annotations = ports.annotations()
    local index = indices[position]
    local item = annotations[index]
    if not item then return end
    local targets = {}
    for i, selected in ipairs(indices) do targets[i] = annotations[selected] end
    local note = { item = item, total = #indices, position = position }

    function note.currentIndex()
        return rules.indexOf(ports.annotations(), item, index)
    end

    function note.remove(only_text, close)
        local current = note.currentIndex()
        if not current then return end
        if only_text then
            if ports.clearText(item) then close() end
        else
            close()
            return ports.delete(current)
        end
    end

    local function markerSaved()
        local current = note.currentIndex()
        if not current then return end
        if not item.note then
            ports.delete(current)
        else
            ports.refreshMarker()
        end
    end

    function note.edit()
        local current = note.currentIndex()
        if not current then return end
        if item.drawer == "none" then
            ports.editMarker(current, markerSaved)
        else
            ports.edit(current)
        end
    end

    function note.editHighlight()
        local current = note.currentIndex()
        if current then ports.editHighlight(current) end
    end

    function note.isPresent()
        return note.currentIndex() ~= nil and item.note ~= nil
    end

    function note.go(step)
        local live, destination = rules.navigate(ports.annotations(), targets, note.total, position, step)
        if destination then ports.open(live, destination) end
    end

    return note
end
