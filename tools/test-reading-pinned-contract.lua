-- Native ReaderHighlight and KindleHF selection hooks, no device or database.
local core = "runtime/kindlehf-v2025.10/koreader/frontend/"
local Widget = dofile(core .. "ui/widget/eventlistener.lua")
local function noop() end
local settings = {}
function settings:isTrue(key) return key == "kindle_highlight_position_migrated" end
function settings:readSetting(_, default) return default end
local input = { resetState = function() return "reset" end }
local loaded = {
    device = { input = input, screen = {}, isTouchDevice = function() return true end },
    datastorage = { getDataDir = function() return "addons" end },
    logger = { warn = noop, dbg = noop },
    gettext = setmetatable({ pgettext = translate }, { __call = function(_, text) return text end }),
    ["ui/widget/container/inputcontainer"] = Widget,
    ["ui/uimanager"] = { setDirty = noop, scheduleIn = noop, unschedule = noop },
}
local env = setmetatable({
    G_reader_settings = settings, G_defaults = { readSetting = function() return {} end },
    package = { loaded = loaded }, require = function(name) return loaded[name] or {} end,
}, { __index = _G })
function env.dofile(path)
    local file = path:gsub("/patches/kindlehf/", "/modules/kindlehf/")
    return setfenv(assert(loadfile(file)), env)()
end
local Geom = env.dofile(core .. "ui/geometry.lua")
loaded["ui/geometry"] = Geom
local Highlight = env.dofile(core .. "apps/reader/modules/readerhighlight.lua")
loaded["apps/reader/modules/readerhighlight"] = Highlight
env.dofile("addons/patches/2-highlight-compact.lua")
env.dofile("addons/patches/29-pinned-reading.lua")
local reading = loaded.kindle_pin_reading

local function point(x) return Geom:new{ x = x, y = 52, page = 1 } end
local function gesture(x) return { pos = point(x) } end
local box = Geom:new{ x = 20, y = 40, w = 40, h = 25 }
local reads, timers, paints, erased = 0, 0, 0, 0
local ui = loaded["ui/uimanager"]
function ui:setDirty() paints = paints + 1 end
function ui:scheduleIn() timers = timers + 1 end
local doc = { resizes = 0 }
function doc:getWordFromPosition(pos, dry)
    reads = reads + 1
    if self.tapping then self.dry, self.drawn = dry, nil end
    if pos.x < 20 then return end
    if pos.x > 160 then error("word unavailable") end
    local x = pos.x < 65 and 30 or pos.x < 115 and 70 or 130
    local rect = box:copy()
    rect.x = x - 10
    local text = x == 70 and "key" or "silver"
    if self.pdf then return { word = text, pos = pos, sbox = rect, pbox = rect } end
    return { pos0 = "a" .. x, pos1 = "b" .. x, word = text, sbox = rect }
end
function doc:getTextFromPositions(a, b)
    if self.fail then error("pan") end
    return { pos0 = "a" .. a.x, pos1 = "b" .. b.x, sboxes = { box },
        text = a.x == b.x and "silver" or "silver key" }
end
doc.getImageFromPosition = noop
function doc:getTextFromXPointers(a, b, draw)
    assert(draw and a and b)
    self.drawn = a
end
function doc:clearSelection() erased = erased + 1 end
function doc:setViewDimen() self.resizes = self.resizes + 1 end
local size = Geom:new{ w = 600, h = 800 }
local footer = { footer_positioner = { dimen = size:copy() }, getHeight = function() return 30 end }
local view = {
    view_mode = "page", state = { page = 1 }, dimen = size, footer = footer,
    highlight = { visible_boxes = {}, temp = {} }, recalculate = noop,
    resetHighlightBoxesCache = noop, getScreenPageArea = function(self) return self.dimen end,
    screenToPageTransform = function(_, pos) return pos end,
    pageToScreenTransform = function(_, _, rect) return rect end,
}
function view:onPageUpdate(page) self.state.page = page end
local rolling = { xpointer = "top", current_pos = 100, onUpdatePos = noop }
local native, menus, lookups = 0, 0, {}
local reader = {
    view = view, rolling = rolling, document = doc, dimen = size, _zones = {},
    link = { getLinkFromGes = noop },
    dictionary = { onLookupWord = function() native = native + 1 end },
    onClose = function(self) assert(self.dimen == size) end,
}
function reader:registerTouchZones(zones)
    for _, zone in ipairs(zones) do self._zones[zone.id] = zone end
end
local h = Highlight:extend{ ui = reader, view = view, allow_corner_scroll = true }
reader.highlight = h
function h:onShowHighlightMenu()
    menus = menus + 1
    self.highlight_dialog = { onCloseWidget = function()
        h.highlight_dialog = nil
        h:clear()
    end }
end
h:setupTouchZones()
local minibar = Geom:new{ y = 740, h = 60 }
reader._zones.readerfooter_tap = { gs_range = { range = minibar } }
local zone = reader._zones.readerhighlight_hold_release
local original, reset = zone.handler, input.resetState
local function word(x)
    assert(h:onHold(nil, gesture(x)))
    assert(zone.handler(gesture(x)))
end
word(30)
assert(native == 1 and not reader._kindle_pin_reading)
local config = { showPin = true, channels = "both", clearTap = false }
loaded.kindle_button_layouts = { get = function() return config end }
local pin, active, reject
local requests = 0
pin = env.dofile("addons/modules/kindlehf/pinned/session.lua")({
    settings = loaded.kindle_button_layouts.get, bind = noop, retire = noop, missing = noop,
    attach = reading.attach, detach = reading.detach, visible = function() return true end,
    render = function(s) s.area = Geom:new{ y = 524, w = 600, h = 276 } end,
    request = function(r, channel, text, selection)
        assert(r == reader and selection == h.selected_text and text == selection.text)
        requests = requests + 1
        if reject == "throw" then error("lookup") end
        if reject == "pending" then return true end
        if reject then return false end
        lookups[#lookups + 1] = channel .. ":" .. text
        return pin.attach({}, r, channel, text, selection)
    end,
})
loaded.kindle_pin = pin
local function open()
    local panel = {}
    assert(pin.attach(panel, reader, "dict", h.selected_text.text, h.selected_text) and pin.toggle(panel))
    active = pin.current(reader)
    assert(reader._kindle_pin_reading)
end
local function tap(x)
    local before = reads
    doc.tapping, doc.dry = true, nil
    assert(reader._zones.readerhighlight_tap.handler(gesture(x)))
    doc.tapping = false
    assert(reads == before or reads == before + 1 and doc.dry)
end
open()
local scheduled = timers
tap(70)
assert(requests == 1 and #lookups == 1 and lookups[1] == "dict:key", "tap must look up a word immediately")
assert(h.selected_text == active.selection and h.hold_pos == h.released_hold_pos and doc.drawn == "a70")
assert(timers == scheduled and doc.resizes == 0 and size.h == 800 and minibar.y == 740)
local function unchanged()
    local selection, count, dirty, clears = h.selected_text, #lookups, paints, erased
    for _, x in ipairs{ 71, 1, 100, 161 } do tap(x) end
    assert(h.selected_text == selection and active.selection == selection and #lookups == count)
    assert(doc.pdf and view.highlight.temp[3] == selection.sboxes or doc.drawn == selection.pos0)
    assert(paints == dirty and erased == clears and timers == scheduled)
end
unchanged()
config.clearTap = true
active.expanded = true
unchanged()
assert(active.expanded and requests == 1)
local note
view.highlight.visible_boxes = { { rect = box, index = 7 } }
function h:showChooseHighlightDialog(indices)
    note = indices[1]
    return true
end
tap(30)
assert(note == 7 and #lookups == 1 and h.selected_text == active.selection)
view.highlight.visible_boxes = {}
reject = true
tap(30)
assert(h.selected_text == active.selection and doc.drawn == "a70")
reject = "throw"
local ok, err = pcall(tap, 30)
doc.tapping = false
assert(not ok and err:find("lookup") and not active.pending)
assert(h.selected_text == active.selection and doc.drawn == "a70")
reject = false
local before = erased
word(70)
assert(#lookups == 1 and erased == before)
active.channel = "trans"
tap(30)
tap(130)
assert(#lookups == 3 and lookups[3] == "trans:silver" and active.selection.pos0 == "a130")
assert(h:onHold(nil, gesture(30)))
h:onHoldPan(nil, gesture(70))
assert(zone.handler(gesture(70)) and menus == 1 and #lookups == 3)
h.highlight_dialog:onCloseWidget()
assert(h.selected_text == active.selection and h.selected_text.pos0 == "a130")
assert(h:onHold(nil, gesture(30)))
h:onHoldPan(nil, gesture(70))
assert(zone.handler(gesture(30)) and #lookups == 4 and menus == 1)
assert(h:onHold(nil, gesture(30)))
doc.fail = true
assert(not pcall(h.onHoldPan, h, nil, gesture(70)) and h.allow_corner_scroll)
doc.fail = false
assert(input:resetState() == "reset" and h.selected_text == active.selection)
assert(zone.handler(gesture(70)) and #lookups == 4)
assert(h:onHold(nil, gesture(70)) and #lookups == 4)
assert(zone.handler(gesture(70)) and zone.handler(gesture(70)) and #lookups == 5)
reject = "pending"
tap(30)
local pending, count = active.pending, requests
tap(31)
assert(pending and pending == active.pending and requests == count)
reject = false
view:onPageUpdate(3)
assert(not active.pending and not h.selected_text)
assert(not h.hold_pos and active.view and active.text == "key" and doc.resizes == 0)
reader:onClose()
assert(not pin.current(reader) and zone.handler == original and reset == input.resetState)
assert(not reader._kindle_pin_reading and not rawget(h, "onHold"))
assert(not h:onTap(nil, gesture(70)))
word(70)
assert(native == 2)
for _, interrupt in ipairs({
    function() h:onSuspend() end,
    function() view:rotate() end,
    function() h:onUpdatePos() end,
}) do
    open()
    assert(h:onHold(nil, gesture(30)))
    interrupt()
    assert(not pin.current(reader) and not h.hold_pos and view.dimen == size and reader.dimen == size)
    assert(zone.handler == original and input.resetState == reset)
    word(30)
end
reader.rolling, reader.paging, doc.pdf = nil, {}, true
function view:screenToPageTransform(pos)
    return { x = pos.x, y = pos.y, page = 3, rotation = 0, zoom = doc.zoom or 2 }
end
open()
scheduled = timers
tap(70)
assert(#lookups == 6 and active.selection.pos0.page == 3 and active.selection.pos1.zoom == 2)
assert(active.selection.pboxes[1].x == 60 and view.highlight.temp[3] == active.selection.sboxes)
unchanged()
doc.zoom, view.highlight.temp = 2.5, {}
tap(70)
assert(active.selection.pos0.zoom == 2.5 and view.highlight.temp[3] == active.selection.sboxes and #lookups == 6)
unchanged()
reader:onClose()
assert(reader._kindle_pin_reading == nil and doc.resizes == 0)
print("Pinned reading contracts passed")
