-- A temporary CRE viewport. Keep physical screen size, book navigation,
-- settings and page margins intact. ReaderRolling uses ui.dimen for scrolling.
local Viewport = {}

local function footerZones(reader)
    local zones = {}
    for _, name in ipairs({ "readerfooter_tap", "readerfooter_hold" }) do
        local zone = reader._zones and reader._zones[name]
        local range = zone and zone.gs_range and zone.gs_range.range
        if range and math.abs(range.y + range.h - reader.dimen.h) < 1 then
            zones[range] = range.y
        end
    end
    return zones
end

local function layout(reader, state, height)
    local view = reader.view
    local size = state.full
    if height > 0 then
        size = state.full:copy()
        size.h = size.h - height
    end
    reader.dimen = size
    view.dimen = height == 0 and state.view or size
    if state.footer then
        state.footer.h = height == 0 and state.footer_height or size.h
    end
    -- Move only the bottom-anchored minibar hit areas with the footer.
    for range, y in pairs(state.zones) do range.y = y - height end
    view:resetHighlightBoxesCache()
    view:recalculate()
end

local function position(reader, state, height, selection)
    local doc, rolling, view = reader.document, reader.rolling, reader.view
    local top = rolling.current_pos
    local anchor = rolling.xpointer or doc:getXPointer()
    if view.view_mode == "page" and selection then
        anchor = selection.pos0
    end
    layout(reader, state, height)
    doc:setViewDimen(view.dimen)
    doc:resetCallCache()
    doc:getCurrentPos() -- force CRE to finish layout before resolving XPointers
    rolling.xpointer = anchor
    rolling:updatePos(true) -- native metadata, flows, PageUpdate and DocumentRerendered
    if view.view_mode == "scroll" then
        if height == 0 and not state.moved then top = state.top end
        local footer = view.footer:getHeight()
        local limit = view.dimen.h - footer
        if selection and height > 0 then
            local box = selection.sboxes and selection.sboxes[1]
            local bottom = doc:getPosFromXPointer(selection.pos0) + (box and box.h or 0)
            top = math.max(top, bottom - limit)
        end
        rolling:_gotoPos(math.min(top, math.max(0, doc.info.doc_height - limit)))
        rolling.xpointer = doc:getXPointer()
    end
    if selection then
        selection.sboxes = doc:getScreenBoxesFromPositions(selection.pos0, selection.pos1)
    end
end

local function resize(reader, state, height)
    local doc = reader.document
    local selection = reader.highlight.selected_text
    if not selection or type(selection.pos0) ~= "string" or not selection.pos1 then
        selection = nil
    end
    -- Partial rendering may start an asynchronous reload for a temporary
    -- height. Pause it for this layout only, never change the user's setting.
    local partial = doc:isPartialRerenderingEnabled()
    if partial then doc:enablePartialRerendering(false) end
    local ok, err = pcall(function()
        doc:enableInternalHistory(true)
        position(reader, state, height, selection)
    end)
    local restored, reason = pcall(doc.enableInternalHistory, doc, false)
    if partial then doc:enablePartialRerendering(true) end
    if not restored then error(reason, 0) end
    if not ok then error(err, 0) end
    reader.rolling:onRedrawCurrentView()
end

function Viewport.reserve(reader, state, height)
    local doc, view = reader.document, reader.view
    if state.height == height then return true end
    if height == 0 and not state.height then return true end
    if not state.full then
        if not reader.rolling or reader.paging or not doc or not doc.setViewDimen
                or reader.rolling.rendering_state or doc:isRerenderingDelayed() then
            return false
        end
        state.full, state.view = reader.dimen, view.dimen
        state.zones = footerZones(reader)
        state.top = reader.rolling.current_pos
        local footer = view.footer.footer_positioner
        state.footer = footer and footer.dimen
        state.footer_height = state.footer and state.footer.h
    end
    if state.document ~= doc or not doc then return false end
    if height > 0 and state.full.h - height <= view.footer:getHeight() then return false end
    state.resizing = true
    local ok, err = pcall(resize, reader, state, height)
    if not ok and height > 0 then
        -- A failed reflow must not leave the document and its blit buffer
        -- at different sizes. Restore the last working viewport first.
        local restored, reason = pcall(resize, reader, state, state.height or 0)
        if not restored then err = reason end
    end
    state.resizing = nil
    if not ok then error(err, 0) end
    state.height = height
    return true
end

return Viewport
