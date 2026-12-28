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
    -- At paint time the replacement mark is known. Join neighbouring
    -- words on the same line across a thin whitespace gap only. KOReader
    -- merges this with the overlapping update for the new selection.
    local function previous()
        local next_word = highlight.is_word_selection and highlight.selected_text
        local boxes = next_word and next_word.sboxes
        local other = boxes and #boxes == 1 and boxes[1]
        if other and box.y == other.y and box.h == other.h then
            local gap = math.max(box.x - other.x - other.w, other.x - box.x - box.w)
            if gap > 0 and gap <= box.h / 3 then return "ui", box:combine(other) end
        end
        return "ui", box
    end
    local function limit(widget, mode, region)
        if widget == highlight.dialog and mode == "ui" and not region then
            if highlight.ui and highlight.ui.rolling then return previous end
            return mode, box
        end
        return mode, region
    end
    return scoped(limit, native, highlight, ...)
end

-- ScrollTextWidget queues its initial scrollbar rect before the native
-- dialog has a position. A replacement has already discarded that widget
-- when the deferred callback runs. Refresh the actual panel in its place.
function Refresh.construct(native, view)
    local function init(widget, mode, region)
        if widget ~= view or type(mode) ~= "function" then return mode, region end
        return function(...)
            local session = view._pin_session
            if session and session.area then return "ui", session.area:copy() end
            return mode(...)
        end, region
    end
    return scoped(init, native, view)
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
