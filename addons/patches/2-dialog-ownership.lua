local UIManager = require("ui/uimanager")

local Windows = {}

function Windows.ownerOf(widget)
    return widget and widget._kindle_dialog_owner
end

local function registered(owner, child, slot)
    return Windows.ownerOf(child) == owner and child._kindle_dialog_slot == slot
end

function Windows.detach(widget)
    local owner = Windows.ownerOf(widget)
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
    if not widget or Windows.isClosing(widget) then return end
    if UIManager:isWidgetShown(widget) then UIManager:close(widget) end
    Windows.detach(widget)
end

function Windows.lastChild(owner)
    local children = owner and owner._kindle_dialog_children
    return children and children[#children]
end

-- A close callback can remove siblings or add another child. Re-read the
-- live list, but leave a failed child alone until the next close request.
local function closeChildren(children, close)
    local attempted = {}
    local failed, first_error
    local function nextChild()
        for i = #children, 1, -1 do
            if not attempted[children[i]] then return children[i] end
        end
    end
    local child = nextChild()
    while child do
        attempted[child] = true
        local ok, err = pcall(close, child)
        if not ok and not failed then
            failed, first_error = true, err
        end
        child = nextChild()
    end
    if failed then error(first_error, 0) end
end

function Windows.closeChildren(owner)
    local children = owner and owner._kindle_dialog_children
    if children then closeChildren(children, Windows.close) end
end

function Windows.isClosing(widget)
    return widget and widget._kindle_dialog_closing
end

-- Callbacks retained by a previous layout must not act on its replacement.
function Windows.isActive(widget)
    if not widget or not UIManager:isWidgetShown(widget) then return false end
    while widget do
        if Windows.isClosing(widget) then return false end
        local owner, slot = Windows.ownerOf(widget), widget._kindle_dialog_slot
        if slot and (not owner or owner[slot] ~= widget) then return false end
        widget = owner
    end
    return true
end

function Windows.confirm(owner, dialog, slot)
    local confirm = dialog.ok_callback
    local running = false
    function dialog.ok_callback(...)
        if running or not Windows.isActive(dialog) then return end
        running = true
        local ok, result = pcall(confirm, ...)
        running = false
        if not ok then error(result, 0) end
        return result
    end
    Windows.show(owner, dialog, slot)
end

local function closeSubtree(widget, close)
    Windows.closeChildren(widget)
    if close then return close(widget) end
end

local function watch(widget)
    if widget._kindle_dialog_watched then return end
    local close = widget.onCloseWidget
    widget._kindle_dialog_watched = true
    function widget:onCloseWidget()
        if Windows.isClosing(self) or not UIManager:isWidgetShown(self) then return end
        self._kindle_dialog_closing = true
        local ok, result = pcall(closeSubtree, self, close)
        self._kindle_dialog_closing = nil
        if not ok then error(result, 0) end
        -- UIManager removes the widget from its stack after CloseWidget returns.
        Windows.detach(self)
        return result
    end
end

local function reserve(owner, child, slot, close)
    local ancestor = owner
    while ancestor do
        if ancestor == child then error("Circular dialog ownership", 0) end
        ancestor = Windows.ownerOf(ancestor)
    end
    if slot and owner[slot] ~= child then
        local previous = owner[slot]
        if Windows.isClosing(previous) then error("Dialog slot is closing", 0) end
        close(previous)
        if owner[slot] and owner[slot] ~= child then error("Dialog slot was replaced", 0) end
    end
end

-- Keep the child's old registration until its destination is available.
function Windows.track(owner, child, slot)
    if not owner then return end
    reserve(owner, child, slot, Windows.close)
    Windows.detach(child)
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
    -- A slot exists only on its owner. Rollback must match what track can register.
    if not owner then slot = nil end
    if UIManager:isWidgetShown(child) then
        if owner and not registered(owner, child, slot) then
            Windows.track(owner, child, slot)
        end
        return
    end
    Windows.track(owner, child, slot)
    local ok, err = pcall(UIManager.show, UIManager, child)
    if not ok then
        -- Show runs after insertion and may transfer ownership. Only roll back
        -- our own registration. A failed close keeps the child for a retry.
        if registered(owner, child, slot) then
            pcall(Windows.close, child)
        end
        error(err, 0)
    end
end

package.loaded.kindle_dialog_ownership = Windows
