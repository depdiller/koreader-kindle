local UIManager = require("ui/uimanager")

local Windows = {}

function Windows.detach(widget)
    local owner = widget._kindle_dialog_owner
    if not owner then return end
    local children = owner._kindle_dialog_children
    for i, child in ipairs(children) do
        if child == widget then
            table.remove(children, i)
            break
        end
    end
    local slot = widget._kindle_dialog_slot
    if slot and owner[slot] == widget then owner[slot] = nil end
    widget._kindle_dialog_owner = nil
    widget._kindle_dialog_slot = nil
end

function Windows.close(widget)
    if not widget then return end
    Windows.detach(widget)
    if UIManager:isWidgetShown(widget) then UIManager:close(widget) end
end

function Windows.lastChild(owner)
    local children = owner and owner._kindle_dialog_children
    return children and children[#children]
end

function Windows.closeChildren(owner)
    local child = Windows.lastChild(owner)
    while child do
        Windows.close(child)
        child = Windows.lastChild(owner)
    end
end

function Windows.isClosing(widget)
    return widget and widget._kindle_dialog_closing
end

local function watch(widget)
    if widget._kindle_dialog_watched then return end
    local close = widget.onCloseWidget
    widget._kindle_dialog_watched = true
    function widget:onCloseWidget()
        if Windows.isClosing(self) then return end
        self._kindle_dialog_closing = true
        Windows.detach(self)
        Windows.closeChildren(self)
        local result = close and close(self)
        self._kindle_dialog_closing = nil
        return result
    end
end

-- Track dialogs opened by native widgets as well as dialogs created by the caller.
function Windows.track(owner, child, slot)
    if not owner then return end
    Windows.detach(child)
    if slot then Windows.close(owner[slot]) end
    local children = owner._kindle_dialog_children or {}
    owner._kindle_dialog_children = children
    children[#children + 1] = child
    child._kindle_dialog_owner = owner
    child._kindle_dialog_slot = slot
    if slot then owner[slot] = child end
    watch(owner)
    watch(child)
end

function Windows.show(owner, child, slot)
    Windows.track(owner, child, slot)
    UIManager:show(child)
end

package.loaded.kindle_dialog_ownership = Windows
