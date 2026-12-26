local Anchors = dofile("addons/modules/kindlehf/ui/action-anchors.lua")

local viewport = { x = 0, y = 0, w = 300, h = 400 }
local box = { w = 100, h = 40 }
local trigger = { x = 125, y = 150, w = 50, h = 20 }

local function assertPosition(pos, x, y)
    assert(pos.x == x and pos.y == y and pos.w == box.w and pos.h == 0,
        ("Unexpected anchor %d,%d, wanted %d,%d"):format(pos.x, pos.y, x, y))
end

local function place(options)
    return Anchors.place(box, trigger, options, viewport, 4, 12, 8)
end

local anchor, overlap, attached, covered, backdrop = place{ prefer_down = true }
assertPosition(anchor, 100, 174)
assert(overlap == 0 and attached and covered == 0 and not backdrop)

anchor, overlap, attached = place{ prefer_down = false }
assertPosition(anchor, 100, 106)
assert(overlap == 0 and attached)

local selected = { x = 100, y = 174, w = 100, h = 40 }
anchor, overlap, attached, covered = place{
    prefer_down = true, selection = { selected }, keep_selection_visible = true,
}
assertPosition(anchor, 100, 106)
assert(overlap == 0 and attached and covered == 0)

local guide = { x = 0, y = 151, w = 300, h = 30 }
anchor, overlap, attached = place{ prefer_down = true, protected = { guide } }
assert(anchor.y + box.h <= guide.y, "Popup covered a protected control")
assert(overlap == 0 and attached)

assertPosition(Anchors.selection(box, {}, nil, "top", 300, 400, 4), 100, 4)
assertPosition(Anchors.selection(box, {}, nil, "bottom", 300, 400, 4), 100, 356)
assert(Anchors.selection(box, {}, nil, "center", 300, 400, 4) == nil)
assert(Anchors.selection(box, {}, nil, nil, 300, 400, 4) == nil)

local tall = { x = 30, y = 24, w = 100, h = 350 }
assertPosition(Anchors.selection(box, { tall }, tall, nil, 300, 400, 4), 134, 179)

-- A title menu fits exactly below or above. One pixel less triggers the fallback.
local icon = { x = 110, y = 40, w = 20, h = 20 }
assertPosition(Anchors.title(box, icon, 300, 100, false), 110, 60)
assertPosition(Anchors.title(box, icon, 300, 100, true), 30, 60)
assertPosition(Anchors.title(box, icon, 300, 99, true), 30, 0)
assert(Anchors.title(box, icon, 300, 39, false) == nil)
assert(Anchors.title(box, { x = 0, y = 39, w = 20, h = 20 }, 300, 98, false) == nil)
assertPosition(Anchors.title(box, { x = 0, y = 0, w = 20, h = 20 }, 300, 60, true), 0, 20)
assertPosition(Anchors.title(box, { x = 280, y = 0, w = 20, h = 20 }, 300, 60, false), 200, 20)

print("Action anchor placement passed")
