-- Exercise the late hooks, geometry, event routing and real dialog ownership.
package.path = "runtime/kindlehf-v2025.10/koreader/frontend/?.lua;" .. package.path
local loaded = package.loaded
local function noop() end
loaded.dbg = { guard = noop }
local Widget = require("ui/widget/widget")
local Container = require("ui/widget/container/widgetcontainer")
local Geom = require("ui/geometry")
table.pack = table.pack or function(...) return { n = select("#", ...), ... } end
local Event = require("ui/event")
local function same(_, n) return n end
local now, paint, hooks = 0, {}, {}
local settings = { showPin = false, channels = "both", clearTap = true, switchStyle = "icon" }
loaded.gettext = function(label) return label end
loaded.datastorage = { getDataDir = function() return "addons" end }
loaded.device = {
    isTouchDevice = function() return true end, input = { group = {} },
    screen = { getWidth = function() return 600 end, getHeight = function() return 800 end, scaleByDPI = same },
}
loaded["ui/time"] = { now = function() return now end, ms = function(ms) return ms end }
loaded["ui/font"] = { getFace = noop }
loaded["ffi/blitbuffer"] = {}
loaded.kindle_action_layout = { target = function() return 61 end, buttonHeight = function() return 55 end }
loaded.kindle_button_layouts = {
    get = function() return settings end,
    apply = function(cfg)
        if not cfg then return nil, "invalid" end
        settings = cfg
        return true
    end,
}
loaded.kindle_pin_reading = {
    attach = function() table.insert(hooks, "attach") return true end,
    detach = function() table.insert(hooks, "detach") end,
}
local ui = { setDirty = noop }
function ui:isWidgetShown(w) return w.shown end
function ui:show(w)
    w.shown = true
    if w.onShow then w:onShow() end
end
function ui:close(w)
    w:handleEvent(Event:new("CloseWidget"))
    w.shown = false
end
loaded["ui/uimanager"] = ui
local fake = Widget:extend{ free = noop, dimen = Geom:new{ w = 500, h = 68 } }
function fake:paintTo(bb, x, y) paint[self.text or ""] = true; if self.icon == "hl.pin" then bb.pin_y = y end end
for _, name in ipairs{ "textwidget", "iconwidget", "infomessage", "buttontable", "inputdialog" } do
    loaded["ui/widget/" .. name] = fake
end
loaded["ui/widget/container/inputcontainer"] = Container
dofile("addons/patches/2-dialog-ownership.lua")
local Windows = loaded.kindle_dialog_ownership
local reader = { highlight = {}, document = {}, handleEvent = function(self) self.routed = true end }
function reader.highlight:clear() self.selected_text = nil end
local function title()
    return { width = 568, left_button = { image = {} }, right_button = {}, title_widget = {}, paintTo = noop }
end
local function scroll(h)
    local box = { page_count = 8, page_number = 1, unscheduleClearHighlightAndRedraw = noop }
    return {
        height = h, htmlbox_widget = box, free = noop,
        scrollToRatio = function(_, ratio) box.page_number = 1 + math.floor(8 * ratio) end,
    }
end
local checkPin = dofile("tools/ui/pinned-layouts/lifetime.lua")
local Quick = Container:extend{}
function Quick:init()
    self._book_selection = self.highlight and self.highlight.selected_text
    local row = require("ui/widget/container/centercontainer"):new{
        dimen = Geom:new{ x = 33, y = 41, w = 548, h = 70 }, fake:new{},
    }
    do
        if self.dict_close_callback then row.dimen = nil end -- unpainted override
        local dialog = self
        function row:paintTo(_, x, y)
            self.dimen = Geom:new{ x = x, y = y, w = 548, h = 70 }
            dialog._vocabulary_status_hit = self.dimen
        end
    end
    self.dict_title, self.dict_frame = title(), { { [3] = row } }
    checkPin.row(row[1])
    self.definition_widget, self.movable = fake:new{}, {}
    self.button_table, self.text_widget = fake:new{}, scroll(300)
    self.lookupword, self.displayword = self.word, self.word
    self.displaydictname, self.dict_index = "Oxford", 1
    self[1] = fake:new{}
end
function Quick:_instantiateScrollWidget()
    self.text_widget = scroll(self.definition_height)
end
function Quick:changeDictionary(i) self.dict_index = i end
function Quick:onClose(keep)
    ui:close(self)
    if not keep and self.highlight then self.highlight:clear() end
end
local Dictionary = { ui = reader, dismissLookupInfo = noop, showNoResultsDialog = noop }
reader.dictionary = Dictionary
function Dictionary:showDict(word, results, _, _, done)
    self.dict_window = Quick:new{
        ui = reader, highlight = self.highlight, results = results, word = word, dict_close_callback = done,
    }
    Windows.show(reader, self.dict_window)
end
function Dictionary:onLookupWord(word, _, _, highlight, _, done)
    self.highlight, self.done = highlight, done
    self.reply = function()
        self:showDict(word, { { no_result = word == "absent" }, {} }, nil, nil, done)
    end
    return true
end
loaded["apps/reader/modules/readerdictionary"] = Dictionary
loaded["ui/widget/dictquicklookup"] = Quick
local env = setmetatable({ loadfile = function(path)
    return loadfile((path:gsub("addons/patches/", "addons/modules/")))
end }, { __index = _G })
setfenv(assert(loadfile("addons/patches/290-pinned-lookup.lua")), env)()
local pin = assert(loaded.kindle_pin)
local function session() return pin.current(reader) end
local function gesture(view, x, y, kind)
    view:handleEvent(Event:new("Gesture", { ges = kind or "tap", pos = Geom:new{ x = x, y = y } }))
end
local function draw()
    paint = {}
    local view = session().view
    view[1]:paintTo({ paintRect = noop }, 0, 0)
    return view
end
local function selectWord(text)
    reader.highlight.selected_text = { text = text }
    return reader.highlight.selected_text
end
local silver = selectWord("silver")
Dictionary:onLookupWord("silver", true, nil, reader.highlight)
Dictionary.reply()
assert(not Dictionary.dict_window._pin_origin)
ui:close(Dictionary.dict_window)
settings.showPin = true
Dictionary.reply()
local view = Dictionary.dict_window
assert(not session() and view._pin_origin.selection == silver)
local hit = checkPin.header(view, view.dict_title)
gesture(view, hit.x + 30, hit.y + 30)
assert(session().selection == silver and draw() == view and hooks[1] == "attach" and session().height == 276)
for key, center in pairs{ menu = 36, switch = 357, pin = 426, size = 495, close = 564 } do
    local hit = view._pin_buttons[key]
    assert(hit.x + 30 == center and hit.w == 61 and hit.h == 61)
end
local canceled
loaded.kindle_pin_reading.cancel = function(owner) canceled = owner end
gesture(view, 60, 200, "hold")
gesture(view, 564, 554, "hold_release")
assert(canceled == reader and session().view == view)
reader.routed = nil
view.text_widget.htmlbox_widget.page_number = 4
view.dict_index = 2
gesture(view, 495, 554)
assert(draw() == view and session().expanded and session().height == 441 and #hooks == 1)
assert(view._vocabulary_status_hit == view.dict_frame[1][3].dimen)
local row = view.dict_frame[1][3].dimen
assert(row.w == 548 and row.h == 70 and row.y == 420)
gesture(view, 495, 389)
draw()
now = 400
gesture(view, 495, 389)
assert(not reader.routed and not session().expanded and #hooks == 1)
assert(view.text_widget.htmlbox_widget.page_number == 4)
local queries = 0
loaded.kindle_pin_translation = { request = function(owner, text, selection)
    queries = queries + 1
    assert(owner == reader and selection == silver and text == "silver")
    local translation = Container:new{
        titlebar = title(), title = "Translation · en → es", context = {}, frame = {}, movable = {},
        scroll_text_w = scroll(147), textw = fake:new{}, button_table = fake:new{},
        text_margin = 0, text_padding = 0,
    }
    assert(pin.attach(translation, reader, "trans", text, selection))
    Windows.show(reader, translation)
    return translation
end }
gesture(view, 357, 554, "hold")
assert(queries == 0)
gesture(view, 357, 554)
local translated = draw()
assert(queries == 1 and not view.shown and session().channel == "trans")
Dictionary.highlight = nil -- Native bword:// follow-up closed before returning from Translate.
gesture(translated, 357, 554)
view = draw()
assert(view.dict_index == 2 and view.text_widget.htmlbox_widget.page_number == 4)
assert(pin.setExpanded(reader, true) and draw().dict_frame[1][3].dimen.y == 420)
assert(pin.collapse(reader))
assert(not translated.shown and session().selection == silver)
assert(pin.lookup(reader, "dict", "cancel", nil))
Dictionary.done()
assert(not session().pending and session().view == view and session().selection == silver)
assert(pin.lookup(reader, "dict", "key", selectWord("key")))
local stale = Dictionary.reply
assert(pin.lookup(reader, "dict", "absent", selectWord("absent")))
stale()
assert(session().view == view and not Dictionary:showNoResultsDialog("absent"))
Dictionary.reply()
assert(draw() ~= view and paint["No definition found."] and paint.absent and not view.shown)
assert(pin.setExpanded(reader, true))
local missing = draw()
assert(paint.absent and not missing[1].extra and missing[1].dock)
missing.results[1].definition = "There are no enabled dictionaries.\nPlease check the 'Dictionary settings' menu."
assert(draw() == missing and paint["No dictionaries enabled."])
pin.clear(reader)
assert(draw() == missing and session().text == "absent" and session().expanded)
assert(pin.place(reader, true) and draw() == missing and session().area.y == 0)
assert(not pin.place(reader, true) and #hooks == 1)
assert(pin.place(reader, false) and pin.collapse(reader) and session().area.y == 524)
settings.channels = "dict"
assert(not pin.switch(reader))
assert(pin.lookup(reader, "dict", "key", selectWord("key")))
Dictionary.reply()
view = draw()
assert(not view._pin_buttons.switch and session().text == "key" and not session().expanded)
assert(pin.toggle(view) and not session() and view.shown and hooks[2] == "detach" and #hooks == 2)
assert(not view.dict_frame[1][3].dimen)
assert(pin.toggle(view) and not loaded.kindle_button_layouts.apply(nil) and session())
assert(loaded.kindle_button_layouts.apply({ showPin = false, channels = "both" }))
view.dict_frame[1][3]:paintTo({ paintRect = noop }, 0, 20)
assert(not session() and not view._pin_button and view.shown)
settings.showPin = true
assert(pin.toggle(view) and pin.lookup(reader, "dict", "absent", nil))
assert(pin.close(reader) and not session() and not view.shown)
assert(Dictionary:showNoResultsDialog("absent", nil, nil, nil, nil, Dictionary.done))
Dictionary.reply()
assert(not Windows.lastChild(reader) and not reader.highlight.selected_text)
-- R18: unpin keeps the current page when the original range is gone.
reader.highlight.selected_text = silver
translated = loaded.kindle_pin_translation.request(reader, "silver", silver)
checkPin.header(translated, translated.titlebar)
assert(pin.toggle(translated))
reader.highlight:clear()
assert(pin.toggle(translated) and not translated.shown and not session())
checkPin.stress(reader, pin, Dictionary, Quick)
print("Pinned lookup contract OK")
