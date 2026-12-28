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
