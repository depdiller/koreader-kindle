local Sharing = {}

function Sharing.toggle(state, field)
    state[field] = not state[field]
    if field == "use_annotations" and state.use_annotations then
        state.use_highlights = true
    end
    return state[field]
end

-- Returns the notice to display when an action starts requesting data.
function Sharing.notice(field, features)
    if field == "use_book_text" then
        if not features.enable_book_text_extraction then return "text_permission" end
        return "text_enabled"
    elseif field == "use_highlights" then
        if features.enable_highlights_sharing ~= true and features.enable_annotations_sharing ~= true then
            return "highlights_permission"
        end
    elseif field == "use_annotations" then
        if features.enable_annotations_sharing ~= true then return "annotations_permission" end
    elseif field == "use_notebook" then
        if features.enable_notebook_sharing ~= true then return "notebook_permission" end
        return "notebook_enabled"
    end
end

return Sharing
