local UIManager = require("ui/uimanager")

-- The answer and retry adapters share the existing ActiveChatViewer slot.
-- Read it at callback time, including after a nested viewer has closed.
local Active = {}

function Active.current()
    return _G.ActiveChatViewer
end

function Active.release(viewer)
    if Active.current() == viewer then _G.ActiveChatViewer = nil end
end

-- A reply replaces its own viewer (including any parent restored on close).
function Active.retire(viewer)
    UIManager:close(viewer)
    _G.ActiveChatViewer = nil
end

function Active.show(viewer)
    _G.ActiveChatViewer = viewer
    UIManager:show(viewer)
end

function Active.closeAbove(parent)
    local viewer = Active.current()
    while viewer and viewer ~= parent do
        UIManager:close(viewer)
        Active.release(viewer)
        viewer = Active.current()
    end
end

function Active.deferIfCovered(viewer, class)
    local active = Active.current()
    local parent = active and active._vocabulary_parent
    while getmetatable(parent) == class do
        if parent == viewer then
            viewer._pending_screen_change = true
            return true
        end
        parent = parent._vocabulary_parent
    end
end

local function resume(viewer)
    if Active.current() == viewer and UIManager:isWidgetShown(viewer) then
        viewer:_handleScreenChange()
    end
end

function Active.restoreParent(viewer, class)
    if Active.current() ~= viewer or viewer._recreating then return end
    local ownership = package.loaded.kindle_dialog_ownership
    _G.ActiveChatViewer = nil
    local parent = viewer._vocabulary_parent
    while getmetatable(parent) == class do
        if UIManager:isWidgetShown(parent) and not (ownership and ownership.isClosing(parent)) then
            _G.ActiveChatViewer = parent
            if parent._pending_screen_change then
                UIManager:nextTick(function() resume(parent) end)
            end
            return
        end
        parent = parent._vocabulary_parent
    end
end

return Active
