-- The temporary refresh policy must never leak to the next reader event.
local seen
local function dirty(_, widget, mode, region, tag)
    seen = { widget, mode, region, tag }
end
local ui = { setDirty = dirty }
package.loaded["ui/uimanager"] = ui
local refresh = dofile("addons/modules/kindlehf/pinned/refresh.lua")
local dialog, area = {}, {}
function area:copy() return self end
local highlight = { dialog = dialog }
local panel = { dict_frame = { dimen = area } }
local function fail() error("native failed", 0) end
local function checkFailure(policy, ...)
    local before = ui.setDirty
    local ok, err = pcall(policy, fail, ...)
    assert(not ok and err == "native failed" and ui.setDirty == before)
end

checkFailure(refresh.word, highlight, area)
checkFailure(refresh.construct, panel)
local function init(view)
    ui:setDirty(view, function() return "ui", dialog end)
end
refresh.construct(init, panel)
assert(select(2, seen[2]()) == dialog)
panel._pin_session = { area = area }
assert(select(2, seen[2]()) == area)
checkFailure(refresh.close, panel)
local function change(view, flag)
    assert(view == panel and flag)
    checkFailure(refresh.word, highlight, area)
    ui:setDirty(nil, function() return "flashui", nil, true end)
    local mode, rect, dither = seen[2]()
    assert(mode == "ui" and rect == area and dither)
    ui:setDirty(nil, function() return "ui", dialog end)
    mode, rect = seen[2]()
    assert(mode == "ui" and rect == dialog)
    return true
end
assert(refresh.close(change, panel, true))
refresh.word(function()
    ui:setDirty(dialog, "partial", area, 42)
    assert(seen[2] == "partial" and seen[3] == area and seen[4] == 42)
    ui:setDirty(dialog, "ui")
    assert(seen[3] == area)
    ui:setDirty(panel, "ui")
    assert(seen[3] == nil)
end, highlight, area)
assert(ui.setDirty == dirty)

local scroll = dofile("addons/modules/kindlehf/pinned/scroll.lua")
local widget = { init = fail, scroll_callback = dirty, free = function() end,
    text_widget = { unscheduleClearHighlightAndRedraw = function() end } }
assert(not pcall(scroll.fit, { scroll_text_w = widget, textw = {} }, 99, { ratio = 0 }))
assert(widget.scroll_callback == dirty)

-- Alternating headwords: update starts with the previous lookup_word_text.
local loaded = package.loaded
loaded["ui/font"] = { getFace = function() end }
loaded["ui/widget/textwidget"] = { new = function(_, spec)
    assert(spec.text == "begins")
    return { free = function() end, isTruncated = function() return spec.max_width < 60 end }
end }
loaded["ffi/util"] = { template = function(label, word) return (label:gsub("%%1", word)) end }
loaded.gettext = function(label) return label end
for _, html in ipairs{ false, true } do
    local body = html and "<p>Example</p>" or "Example"
    local native = body .. (html and "<br/>_______<br/>" or "\n_______\n") .. "(query : begins)"
    local view = {
        _pin_session = {}, _pin_word_room = 100, dict_frame = {}, is_html = html,
        results = { { definition = body }, { definition = "Other" } }, word = "begins",
        lookup_word_text = {}, update = function(self)
            if self.fail then fail() end
            self.lookup_word_text.text = self.displayword
            return self.definition
        end,
    }
    scroll.bind(view)
    local function change(i, title, source)
        view.dict_index, view.displayword, view.definition = i, title, source
        local shown = view:update()
        assert(view.definition == source)
        return shown
    end
    assert(change(1, "begins", native) == body and change(2, "begin", "Other") == "Other")
    assert(change(1, "begins", native) == body and change(1, "begin", native) == native)
    assert(change(1, "begins", native .. "!") == native .. "!")
    view._pin_word_room = 50
    assert(change(1, "begins", native) == native)
    view._pin_word_room, view.fail = 100, true
    assert(not pcall(view.update, view) and view.definition == native)
end

local before = { x = 70, y = 52, w = 36, h = 30 }
local after = { x = 110, y = 52, w = 40, h = 30 }
function before:combine(other) assert(other == after) return "pair" end
highlight.ui = { rolling = {} }
refresh.word(function() ui:setDirty(dialog, "ui") end, highlight, before)
assert(select(2, seen[2]()) == before)
highlight.is_word_selection, highlight.selected_text = true, { sboxes = { after } }
assert(select(2, seen[2]()) == "pair")
after.x = 140
assert(select(2, seen[2]()) == before)
after.x, after.y = 110, 82
assert(select(2, seen[2]()) == before)

-- The pointer is above the nominal boundary (524), yet the aligned edge
-- (515) would obscure the entire marked line.
local geometry = dofile("addons/modules/kindlehf/pinned/geometry.lua")
local line = { y = 515, h = 30 }
local doc = { getWordFromPosition = function() return { sbox = line } end }
local session = {
    reader = { rolling = {}, document = doc, highlight = { hold_screen_pos = { y = 522 } } },
    selection = { sboxes = { line } },
}
assert(geometry.fit(session, 600, 800, 276, 190) == 276 and session.at_top)
session.at_top = false
assert(geometry.fit(session, 600, 800, 276, 190) == 285 and not session.at_top)
session.at_top, session.reader.highlight.hold_screen_pos = nil, nil
session.selection.sboxes = { { y = 490, h = 25 } }
assert(geometry.fit(session, 600, 800, 276, 190) == 285 and not session.at_top)
