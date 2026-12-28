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

local function point(x)
    return Geom:new{ x = x, y = 52, page = 1 }
end
local function gesture(x) return { pos = point(x) } end
local box = Geom:new{ x = 20, y = 40, w = 125, h = 25 }
local doc = { resizes = 0, partial = true, info = { doc_height = 5000 } }
function doc:getWordFromPosition(pos)
    if pos.x < 20 then return end
    local text = pos.x == 70 and "key" or "silver"
    return { pos0 = "a" .. pos.x, pos1 = "b" .. pos.x, word = text, sbox = box }
end
function doc:getTextFromPositions(a, b)
    if self.fail then error("pan") end
    return { pos0 = "a" .. a.x, pos1 = "b" .. b.x, sboxes = { box },
        text = a.x == b.x and "silver" or "silver key" }
end
doc.getImageFromPosition = noop
doc.getTextFromXPointers = noop
local erased = 0
function doc:clearSelection() erased = erased + 1 end
function doc:enableInternalHistory(enabled) self.history = enabled end
doc.isRerenderingDelayed = noop
doc.resetCallCache = noop
doc.getCurrentPos = noop
function doc:getScreenBoxesFromPositions() return { box } end
function doc:isPartialRerenderingEnabled() return self.partial end
function doc:enablePartialRerendering(value) self.partial = value end
function doc:setViewDimen(size)
    assert(not self.partial)
    self.resizes = self.resizes + 1
    self.height = size.h
    if self.fail and size.h < 800 then error("layout") end
end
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
rolling.onRedrawCurrentView = noop
function rolling:updatePos(force)
    assert(force and view.dimen.h == doc.height)
    view:onPageUpdate(2)
end
local native, menus, lookups, clears = 0, 0, {}, 0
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
local pin, active, reserved
pin = env.dofile("addons/modules/kindlehf/pinned/session.lua")({
    settings = loaded.kindle_button_layouts.get, bind = noop, retire = noop, missing = noop,
    show = noop, visible = function() return true end,
    reserve = function(r, height) reserved = reading.reserve(r, height) end,
    render = function(s)
        s.folded = s.empty and not s.expanded
        return s.folded and 61 or 276
    end,
    empty = function()
        clears = clears + 1
        return {}
    end,
    request = function(r, channel, text, selection)
        assert(r == reader and selection == h.selected_text and text == selection.text)
        lookups[#lookups + 1] = channel .. ":" .. text
        return pin.attach({}, r, channel, text, selection)
    end,
})
loaded.kindle_pin = pin
local function open()
    local panel = {}
    assert(pin.attach(panel, reader, "dict", "silver", h.selected_text) and pin.toggle(panel))
    active = pin.current(reader)
    return reserved
end
assert(open() and reading.reserve(reader, 276))
assert(doc.partial and doc.height == 524 and footer.footer_positioner.dimen.h == 524)
assert(size.h == 800 and minibar.y == 464 and rolling.xpointer == "a30" and doc.resizes == 1)
assert(h:onHold(nil, gesture(70)) and #lookups == 0)
assert(zone.handler(gesture(70)) and zone.handler(gesture(70)))
assert(#lookups == 1 and lookups[1] == "dict:key" and native == 1)
local before = erased
word(70)
assert(#lookups == 1 and erased == before)
active.channel, active.expanded = "trans", true
word(30)
word(130)
assert(#lookups == 3 and lookups[3] == "trans:silver")
assert(h:onHold(nil, gesture(30)))
h:onHoldPan(nil, gesture(70))
assert(zone.handler(gesture(70)) and menus == 1 and #lookups == 3)
h.highlight_dialog:onCloseWidget()
assert(h.selected_text == active.selection and h.selected_text.pos0 == "a130")
assert(h:onHold(nil, gesture(30)))
h:onHoldPan(nil, gesture(70))
assert(zone.handler(gesture(30)) and #lookups == 4 and menus == 1)
assert(h:onTap(nil, gesture(30)) and clears == 0 and h.hold_pos)
assert(not h:onTap(nil, gesture(1)) and h.hold_pos)
config.clearTap = true
assert(h:onTap(nil, gesture(30)) and not h.hold_pos)
assert(h:onTap(nil, gesture(30)) and clears == 1)
word(30)
assert(#lookups == 5 and not active.folded)
assert(h:onHold(nil, gesture(30)))
doc.fail = true
assert(not pcall(h.onHoldPan, h, nil, gesture(70)) and h.allow_corner_scroll)
doc.fail = false
assert(input:resetState() == "reset" and h.selected_text == active.selection)
assert(zone.handler(gesture(70)) and #lookups == 5)
word(70)
view:onPageUpdate(3)
assert(not h.hold_pos and active and doc.resizes == 3)
rolling.xpointer = "page3"
reader:onClose()
assert(not pin.current(reader) and rolling.xpointer == "page3" and doc.height == 800)
assert(zone.handler == original and reset == input.resetState and not rawget(h, "onHold"))
assert(minibar.y == 740)
word(70)
assert(native == 2)
for _, interrupt in ipairs({
    function() h:onSuspend() end,
    function() view:rotate() end,
    function() h:onUpdatePos() end,
    function() reader:onFlushSettings() end,
}) do
    assert(open() and h:onHold(nil, gesture(30)))
    interrupt()
    assert(not pin.current(reader) and not h.hold_pos and view.dimen == size and reader.dimen == size)
    assert(zone.handler == original and input.resetState == reset)
end
doc.fail = true
assert(not open() and doc.partial and not doc.history and doc.height == 800 and reader.dimen == size)
reader:onClose()
doc.fail = false
-- Exercise native scroll steps and the last-screen clamp at the reduced height.
local stream = assert(io.open(core .. "apps/reader/modules/readerrolling.lua"))
local source = stream:read("*a")
stream:close()
env.ReaderRolling = rolling
env.Event = { new = function(_, name, value) return { name = name, value = value } end }
env.logger, env.UIManager = loaded.logger, loaded["ui/uimanager"]
for _, method in ipairs({ "_gotoPos", "onGotoViewRel" }) do
    local body = assert(source:match("function ReaderRolling:" .. method .. "%(.-\nend"))
    setfenv(assert(loadstring(body, method)), env)()
end
rolling.ui, rolling.view = reader, view
view.view_mode, view.footer_visible, footer.settings = "scroll", true, {}
view.dim_area, view.state.pos = { clear = noop }, rolling.current_pos
function view:onPosUpdate(pos) self.state.pos = pos end
function reader:handleEvent(event)
    if event.name == "PosUpdate" then
        view:onPosUpdate(event.value)
        rolling.current_pos = event.value
    end
end
function doc:gotoPos(pos) self.position = pos end
function doc:getXPointer() return "xp" .. self.position end
function doc:getCurrentPage() return 1 end
function doc:getPosFromXPointer() return 770 end
word(70)
assert(open() and rolling.current_pos == 301)
reader:onClose()
assert(rolling.current_pos == 100)
assert(open() and rolling:onGotoViewRel(1))
assert(rolling.current_pos == 795 and rolling.xpointer == "xp795")
reader:onClose()
assert(rolling.current_pos == 795 and view.dimen == size)
assert(open() and rolling:onGotoViewRel(50) and rolling.current_pos == 4506)
reader:onClose()
assert(rolling.current_pos == 4230)
reader.rolling, reader.paging = nil, {}
assert(not open() and reader.dimen == size)
reader:onClose()
assert(reader._kindle_pin_reading == nil)
print("Pinned reading contracts passed")
