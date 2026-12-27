local Input = require("device").input
local UIManager = require("ui/uimanager")
local ReaderUI = require("apps/reader/readerui")

-- A queued pan may never have drawn a page. Only commit displayed movement.
local function panOutcome(started, scrolling, moved)
    if not started then return "idle" end
    if scrolling and moved then return "commit" end
    return "discard"
end

local function finishPan(reader, was_scrolling, repaint)
    local pan = reader.paging or reader.rolling
    if not pan then return end
    local outcome = panOutcome(pan._pan_started, was_scrolling, pan._pan_has_scrolled)
    if outcome == "idle" then return end
    if outcome == "commit" then
        if reader.rolling and reader.document then
            reader.rolling.xpointer = reader.document:getXPointer()
        end
        if repaint then repaint(reader.dialog) end
    end
    pan._pan_started = false
    pan._pan_has_scrolled = false
    pan._pan_page_states_to_restore = nil
end

local function resetScroll(reader, repaint)
    local was_scrolling = UIManager.currently_scrolling
    UIManager.currently_scrolling = false
    if not reader then return end
    if reader.scrolling then reader.scrolling:cancelInertialScroll() end
    finishPan(reader, was_scrolling, repaint)
end

local function refresh(dialog)
    UIManager:setDirty(dialog, "partial")
end

local resetState = Input.resetState

function Input:resetState()
    resetState(self)

    -- Dropping touch contacts prevents PanRelease from clearing the fast refresh override.
    resetScroll(ReaderUI.instance, refresh)
end

local closeReader = ReaderUI.onClose

function ReaderUI:onClose(...)
    if self == ReaderUI.instance then
        -- SaveSettings and CloseDocument must see the final reading position.
        resetScroll(self)
    end
    return closeReader(self, ...)
end

local close = UIManager.close

function UIManager:close(widget, ...)
    local reader = ReaderUI.instance
    if reader and widget == reader.dialog then
        -- A failed book switch can return to the file browser without another input reset.
        resetScroll(reader)
    end
    return close(self, widget, ...)
end
