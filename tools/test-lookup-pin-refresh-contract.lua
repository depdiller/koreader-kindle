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
local reader = { view = { dialog = dialog } }
local highlight = { dialog = dialog }
local panel = { dict_frame = { dimen = area } }
local function fail() error("native failed", 0) end
local function checkFailure(policy, ...)
    local before = ui.setDirty
    local ok, err = pcall(policy, fail, ...)
    assert(not ok and err == "native failed" and ui.setDirty == before)
end

checkFailure(refresh.word, highlight, area)
checkFailure(refresh.resize, reader)
checkFailure(refresh.close, panel)
local function change(view, flag)
    assert(view == panel and flag)
    checkFailure(refresh.resize, reader)
    ui:setDirty(nil, function() return "flashui", nil, true end)
    local mode, rect, dither = seen[2]()
    assert(mode == "ui" and rect == area and dither)
    ui:setDirty(nil, function() return "ui", dialog end)
    mode, rect = seen[2]()
    assert(mode == "ui" and rect == dialog)
    return true
end
assert(refresh.close(change, panel, true))
local function resize()
    ui:setDirty(dialog, "partial", area, 42)
    assert(seen[2] == "ui" and seen[3] == area and seen[4] == 42)
    ui:setDirty(panel, "partial")
    assert(seen[2] == "partial" and seen[3] == nil)
end
refresh.resize(resize, reader)
refresh.word(function()
    ui:setDirty(dialog, "ui")
    assert(seen[3] == area)
    ui:setDirty(panel, "ui")
    assert(seen[3] == nil)
end, highlight, area)
assert(ui.setDirty == dirty)
