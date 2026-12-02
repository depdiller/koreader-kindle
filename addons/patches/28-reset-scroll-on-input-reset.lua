local Input = require("device").input
local UIManager = require("ui/uimanager")

local function active_reader()
    local ReaderUI = package.loaded["apps/reader/readerui"]
    return ReaderUI and ReaderUI.instance
end

local function reset_scroll(reader)
    UIManager.currently_scrolling = false

    -- The next gesture must start with fresh relative coordinates.
    local scrolling_reader = reader and (reader.paging or reader.rolling)
    if scrolling_reader and scrolling_reader._pan_started then
        scrolling_reader._pan_started = false
        scrolling_reader._pan_has_scrolled = false
        scrolling_reader._pan_page_states_to_restore = nil
    end
end

local resetState = Input.resetState

function Input:resetState()
    resetState(self)

    -- Dropping touch contacts prevents PanRelease from clearing the fast refresh override.
    reset_scroll(active_reader())
end

local close = UIManager.close

function UIManager:close(widget, ...)
    local reader = active_reader()
    if reader and widget == reader.dialog then
        -- A failed book switch can return to the file browser without another input reset.
        reset_scroll(reader)
    end
    return close(self, widget, ...)
end
