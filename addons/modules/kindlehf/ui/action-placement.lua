local Blitbuffer = require("ffi/blitbuffer")
local Screen = require("device").screen
local Size = require("ui/size")
local Geom = require("ui/geometry")
local Bidi = require("ui/bidi")
local UIManager = require("ui/uimanager")
local Anchors = dofile(require("datastorage"):getDataDir() .. "/patches/kindlehf/ui/action-anchors.lua")

local Placement = {}

-- Menus use screen-space anchors and hit regions. A changed viewport invalidates both.
function Placement.dismissOnViewportChange(dialog)
    local width, height = Screen:getWidth(), Screen:getHeight()
    local rotation = Screen:getRotationMode()
    local function dismiss()
        if UIManager:isWidgetShown(dialog) and (width ~= Screen:getWidth()
                or height ~= Screen:getHeight() or rotation ~= Screen:getRotationMode()) then
            UIManager:close(dialog)
        end
    end
    local function watch(event)
        local handler = dialog[event]
        dialog[event] = function(self, ...)
            UIManager:unschedule(dismiss)
            UIManager:nextTick(dismiss)
            if handler then return handler(self, ...) end
        end
    end
    watch("onSetRotationMode")
    watch("onScreenResize")
end

local function useOpaqueBackdrop(dialog)
    -- A viewport with no clear placement can show the menu on its own surface.
    local paint, show, close = dialog.paintTo, dialog.onShow, dialog.onCloseWidget
    dialog.covers_fullscreen = true
    function dialog:paintTo(bb, x, y)
        bb:fill(Blitbuffer.COLOR_WHITE)
        paint(self, bb, x, y)
    end
    function dialog:onShow()
        if show then show(self) end
        UIManager:setDirty(self, "ui")
    end
    function dialog:onCloseWidget()
        if close then close(self) end
        UIManager:setDirty(nil, "ui")
    end
    if UIManager:isWidgetShown(dialog) then UIManager:setDirty(dialog, "ui") end
end

function Placement.attachAt(dialog, position, use_backdrop)
    if use_backdrop then useOpaqueBackdrop(dialog) end
    -- Matching the popup width keeps this screen position in both layout directions.
    dialog.movable.anchor = function() return position, true end
    -- Keep it attached to the trigger while allowing its own buttons to receive taps.
    dialog.movable.ges_events = {}
    dialog.movable.key_events = {}
    Placement.dismissOnViewportChange(dialog)
end

Placement.overlapArea = Anchors.overlapArea

function Placement.selectionSideMargin()
    return math.ceil(Screen:getWidth() * 0.03)
end

function Placement.selectionAnchor(box, boxes, position)
    local bounds
    if position ~= "center" and position ~= "top" and position ~= "bottom" and #boxes > 0 then
        bounds = Geom.boundingBox(boxes)
    end
    return Anchors.selection(box, boxes, bounds, position, Screen:getWidth(), Screen:getHeight(),
        Size.padding.small, Placement.selectionSideMargin())
end

function Placement.frameClearance()
    return Size.border.window + math.max(Size.padding.button, Screen:scaleBySize(3))
end

function Placement.anchor(box, trigger, options)
    options = options or {}
    local viewport = options.viewport or { x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    local gap = Size.padding.small
    local trigger_gap = gap + Size.border.window + math.max(Size.padding.button, Size.span.vertical_default)
    return Anchors.place(box, trigger, options, viewport, gap, trigger_gap, Placement.frameClearance())
end

function Placement.textSelection(widget)
    local rects = {}
    if widget and widget.dimen then
        for i, rect in ipairs(widget.highlight_rects or {}) do
            rects[i] = { x = widget.dimen.x + rect.x, y = widget.dimen.y + rect.y, w = rect.w, h = rect.h }
        end
    end
    return rects
end

local function ownerFrame(owner)
    return owner and (owner.frame or owner.dict_frame or owner.dialog_frame
        or (owner.movable and owner.movable[1]) or (owner.title_bar and owner[1]))
end

function Placement.attach(dialog, trigger, options, owner)
    local frame = ownerFrame(owner)
    if frame and frame.dimen then
        local placement = {}
        for key, value in pairs(options or {}) do placement[key] = value end
        placement.frames = { frame.dimen }
        for _, ancestor in ipairs(options and options.frames or {}) do
            placement.frames[#placement.frames + 1] = ancestor
        end
        options = placement
    end
    local position, blocked, _, _, use_backdrop = Placement.anchor(dialog.movable[1]:getSize(), trigger, options)
    Placement.attachAt(dialog, position, use_backdrop)
    return position, blocked
end

function Placement.attachTitleMenu(dialog, titlebar, owner, selection, options)
    -- Match the native Dictionary: the icon padding supplies the visible gap.
    local button = titlebar.left_button
    local icon = button.image.dimen
    if not (icon and titlebar.dimen) then return end
    local width = Screen:getWidth()
    local bottom = options and options.viewport_bottom or Screen:getHeight()
    local box = dialog.movable[1]:getSize()
    local position = Anchors.title(box, icon, width, bottom, Bidi.mirroredUILayout())
    if position then
        Placement.attachAt(dialog, position)
        return
    end
    Placement.attach(dialog, icon, {
        parents = { titlebar.dimen, button.dimen },
        selection = selection,
        keep_selection_visible = selection ~= nil,
        prefer_down = true,
        viewport = { x = 0, y = 0, w = width, h = bottom },
    }, owner)
end

return Placement
