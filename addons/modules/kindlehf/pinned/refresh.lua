local UI = require("ui/uimanager")
local Refresh = {}

-- Only wrap synchronous KOReader lifecycle methods, never a network request
-- or the event loop. Nested calls restore the enclosing policy before raising.
local function scoped(adjust, native, ...)
    local dirty = UI.setDirty
    function UI:setDirty(widget, mode, region, ...)
        mode, region = adjust(widget, mode, region)
        return dirty(self, widget, mode, region, ...)
    end
    local ok, result = pcall(native, ...)
    UI.setDirty = dirty
    if not ok then error(result, 0) end
    return result
end

function Refresh.word(native, highlight, box, ...)
    local function limit(widget, mode, region)
        if widget == highlight.dialog and mode == "ui" and not region then return mode, box end
        return mode, region
    end
    return scoped(limit, native, highlight, ...)
end

function Refresh.resize(native, reader, ...)
    -- A temporary viewport triggers a PageUpdate but is not a page turn.
    -- Do not advance KOReader's periodic full refresh counter.
    local function layout(widget, mode, region)
        if widget == reader.view.dialog and mode == "partial" then return "ui", region end
        return mode, region
    end
    return scoped(layout, native, reader, ...)
end

function Refresh.close(native, view, ...)
    local area = view.dict_frame.dimen
    -- KOReader requests a flash on dismissal. The KindleHF override uses
    -- "ui" but still omits the region. Only the old panel needs repainting.
    local function retire(widget, mode, region)
        if widget or type(mode) ~= "function" then return mode, region end
        return function(...)
            local refresh, box, dither = mode(...)
            if not box and (refresh == "ui" or refresh == "flashui") then
                return "ui", area:copy(), dither
            end
            return refresh, box, dither
        end, region
    end
    return scoped(retire, native, view, ...)
end

return Refresh
