local Input = require("device").input
local UIManager = require("ui/uimanager")

local resetState = Input.resetState

function Input:resetState()
    resetState(self)

    -- Dropping touch contacts prevents PanRelease from clearing the fast refresh override.
    UIManager.currently_scrolling = false

    -- The next gesture must start with fresh relative coordinates.
    local ReaderUI = package.loaded["apps/reader/readerui"]
    local reader = ReaderUI and ReaderUI.instance
    local scrolling_reader = reader and (reader.paging or reader.rolling)
    if scrolling_reader and scrolling_reader._pan_started then
        scrolling_reader._pan_started = false
        scrolling_reader._pan_has_scrolled = false
        scrolling_reader._pan_page_states_to_restore = nil
    end
end
