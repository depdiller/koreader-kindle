-- The Reader and FileManager share one answer window. An earlier completion
-- must not replace the viewer created by a newer request.
return function()
    local latest
    return function(ui, reader, active)
        local token, document = {}, ui and ui.document
        latest = token
        return function(current_reader, current_viewer)
            if latest ~= token then return false end
            if ui and ui.document ~= document then return false end
            if reader and reader == ui and current_reader ~= reader then return false end
            if current_viewer and current_viewer ~= active then return false end
            return true
        end
    end
end
