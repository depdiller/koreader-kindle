-- Native Save closes the editor synchronously. Disarm temporary annotation
-- removal before calling it, and only re-arm it for an uncommitted draft.
local Editor = {}

function Editor.action(text, is_new, marker, previous)
    if text ~= "" then return "save" end
    if is_new and marker then return "cancel" end
    if not previous or previous == "" then return "save" end
    return marker and "remove-marker" or "clear-text"
end

local function save(ports, annotation, previous)
    ports.setDiscard(nil)
    local ok, err = pcall(ports.save)
    if ok then return end
    if not ports.isOpen() then error(err, 0) end
    if annotation.note ~= previous then
        -- Persistence succeeded. A downstream controller failed to publish.
        ports.close()
        error(err, 0)
    end
    ports.setDiscard(ports.discard)
    ports.warn(err)
end

function Editor.submit(ports, annotation, previous, is_new, text)
    local action = Editor.action(text, is_new, annotation.drawer == "none", previous)
    if action == "cancel" then return ports.cancel() end
    if action == "save" then return save(ports, annotation, previous) end
    local marker = action == "remove-marker"
    ports.confirm(marker, function()
        if marker and ports.removeFromDetails then
            ports.close()
            return ports.removeFromDetails(true)
        end
        save(ports, annotation, previous)
    end)
end

return Editor
