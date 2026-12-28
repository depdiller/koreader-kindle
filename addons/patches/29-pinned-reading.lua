local DataStorage = require("datastorage")
local Input = require("device").input
local logger = require("logger")
local folder = DataStorage:getDataDir() .. "/patches/kindlehf/pin-reading/"
local Viewport = dofile(folder .. "viewport.lua")
local Mark = dofile(folder .. "mark.lua")
local Gestures = dofile(folder .. "gestures.lua")
local Refresh = dofile(DataStorage:getDataDir() .. "/patches/kindlehf/pinned/refresh.lua")
local Reading = {}

-- Bind only to this reader for the lifetime of the panel. Restore inherited
-- methods as inherited, including the scroll-reset hook installed by patch 28.
local function install(reader, state)
    local function bind(owner, key, handler)
        local previous = rawget(owner, key)
        owner[key] = handler
        table.insert(state.restore, function()
            if rawget(owner, key) == handler then owner[key] = previous end
        end)
    end

    function state.current()
        local pin = package.loaded.kindle_pin
        if reader._kindle_pin_reading == state and state.document == reader.document
                and pin and pin.current then
            return pin, pin.current(reader)
        end
    end

    local function close()
        if state.closing or state.resizing then return end
        state.closing = true
        local pin, session = state.current()
        local ok, err = true
        if session and pin.close then ok, err = pcall(pin.close, reader) end
        if reader._kindle_pin_reading == state then Reading.reserve(reader, 0) end
        if not ok then error(err, 0) end
    end

    local function closeBefore(owner, key)
        local native = owner[key]
        bind(owner, key, function(self, ...)
            close()
            if native then return native(self, ...) end
        end)
    end

    local function onMovement(owner, key, field)
        local native = owner[key]
        bind(owner, key, function(self, value, ...)
            if not state.resizing and self.state[field] ~= value then
                state.moved = (state.moved or 0) + 1
                Gestures.cancel(reader, state)
                local highlight = reader.highlight
                if highlight.hold_pos and not highlight.highlight_dialog then
                    highlight:clear()
                end
            end
            return native(self, value, ...)
        end)
    end

    state.mark, state.refresh = Mark, Refresh
    Gestures.install(reader, state, bind)
    onMovement(reader.view, "onPageUpdate", "page")
    onMovement(reader.view, "onPosUpdate", "pos")
    -- Device:_beforeSuspend flushes the sidecar before broadcasting Suspend.
    -- Restore normal pagination before the footer's doc_pages is persisted.
    closeBefore(reader, "onFlushSettings")
    closeBefore(reader, "onClose")
    closeBefore(reader, "onCloseWidget")
    closeBefore(reader.highlight, "onSuspend")
    closeBefore(reader.view, "rotate")
    closeBefore(reader.view, "onSetDimensions")
    closeBefore(reader.view, "onSetViewMode")
    -- ReaderHighlight receives UpdatePos before ReaderRolling. Keep the
    -- rolling callback identity intact for batched updates and unschedule.
    if reader.rolling then closeBefore(reader.highlight, "onUpdatePos") end

    local reset = Input.resetState
    bind(Input, "resetState", function(self, ...)
        Reading.cancel(reader)
        return reset(self, ...)
    end)
end

function Reading.cancel(reader)
    local state = reader and reader._kindle_pin_reading
    if state then Gestures.cancel(reader, state, true) end
end

function Reading.reserve(reader, height)
    if not reader or not reader.highlight or not reader.view then return false end
    if height > 0 and not reader.document then return false end
    local state = reader._kindle_pin_reading
    if height <= 0 then
        if not state then return true end
        reader._kindle_pin_reading = nil
        for _, restore in ipairs(state.restore) do restore() end
        Gestures.cancel(reader, state)
        height = 0
    elseif not state then
        state = { document = reader.document, restore = {} }
        reader._kindle_pin_reading = state
        install(reader, state)
    end
    local ok, reserved = pcall(Refresh.resize, Viewport.reserve, reader, state, height)
    if not ok then
        logger.warn("Pinned reader could not resize document:", reserved)
        return false
    end
    -- Fixed-layout books keep native dimensions and gestures under an overlay.
    return reserved
end

package.loaded.kindle_pin_reading = Reading
