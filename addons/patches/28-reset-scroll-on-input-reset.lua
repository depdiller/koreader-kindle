local Input = require("device").input
local UIManager = require("ui/uimanager")
local ReaderUI = require("apps/reader/readerui")

local function reset_scroll(reader, repaint)
    local was_scrolling = UIManager.currently_scrolling
    UIManager.currently_scrolling = false
    if not reader then return end

    if reader.scrolling then reader.scrolling:cancelInertialScroll() end
    local scrolling_reader = reader.paging or reader.rolling
    if not scrolling_reader or not scrolling_reader._pan_started then return end

    -- Keep the last displayed position and drop movement that was still queued for PanRelease.
    if was_scrolling and scrolling_reader._pan_has_scrolled then
        if reader.rolling and reader.document then
            reader.rolling.xpointer = reader.document:getXPointer()
        end
        if repaint then UIManager:setDirty(reader.dialog, "partial") end
    end
    scrolling_reader._pan_started = false
    scrolling_reader._pan_has_scrolled = false
    scrolling_reader._pan_page_states_to_restore = nil
end

local resetState = Input.resetState

function Input:resetState()
    resetState(self)

    -- Dropping touch contacts prevents PanRelease from clearing the fast refresh override.
    reset_scroll(ReaderUI.instance, true)
end

local closeReader = ReaderUI.onClose

function ReaderUI:onClose(...)
    if self == ReaderUI.instance then
        -- SaveSettings and CloseDocument must see the final reading position.
        reset_scroll(self)
    end
    return closeReader(self, ...)
end

local close = UIManager.close

function UIManager:close(widget, ...)
    local reader = ReaderUI.instance
    if reader and widget == reader.dialog then
        -- A failed book switch can return to the file browser without another input reset.
        reset_scroll(reader)
    end
    return close(self, widget, ...)
end
