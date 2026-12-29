local Blitbuffer = require("ffi/blitbuffer")
local Screen = require("device").screen
local Size = require("ui/size")
local Geom = require("ui/geometry")
local Bidi = require("ui/bidi")
local UIManager = require("ui/uimanager")
local modules = require("datastorage"):getDataDir() .. "/patches/kindlehf/ui/"
local Anchors = dofile(modules .. "action-anchors.lua")
local Refresh = dofile(modules .. "action-refresh.lua")

local Placement = { refresh = Refresh.dialogHooks(UIManager) }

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

function Placement.attachAt(dialog, position, use_backdrop)
    if use_backdrop then Refresh.backdrop(UIManager, dialog, Blitbuffer.COLOR_WHITE) end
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

-- Match the available space in the actual reader. A generic portrait
-- dialog width can change which button wraps or ends up in More.
function Placement.editorWidth(owner, page, arg)
    local full = Screen:getWidth()
    local standard = math.floor(math.min(full, Screen:getHeight()) * 0.94)
    if page == "preview" and arg and arg.other then owner = owner == "dict" and "trans" or "dict" end
    if owner == "dict" or owner == "article" then
        local large = G_reader_settings.isTrue and G_reader_settings:isTrue("dict_largewindow")
        local frame = full - (large and 2 * Size.margin.default or Screen:scaleBySize(80))
        if owner == "article" then
            local limit = math.min(Screen:scaleBySize(356), frame - 2 * Placement.frameClearance())
            return standard, limit
        end
        local buttons = frame - 2 * (Size.border.window + Size.padding.default)
        return buttons + Placement.menuFrameWidth()
    elseif owner == "trans" or owner == "clip" then
        local buttons = full - Screen:scaleBySize(30) - 2 * Size.padding.default
        return buttons + Placement.menuFrameWidth()
    elseif owner == "book" then
        return full - 2 * Placement.selectionSideMargin()
    end
    return standard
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
