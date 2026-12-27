-- Run from the repository root with luajit tools/test-reading-adapter.lua.
-- Exercise the real highlight, layout and ownership patches with a synchronous window stack.
local function noop() end
local function translate(_, text) return text end
local Screen = { rotation = 0 }
function Screen:getWidth() return self.rotation == 0 and 600 or 800 end
function Screen:getHeight() return self.rotation == 0 and 800 or 600 end
function Screen:getRotationMode() return self.rotation end

local shown, pending = {}, {}
local UIManager = { setDirty = noop }
function UIManager:show(widget) shown[widget] = true end
function UIManager:isWidgetShown(widget) return shown[widget] end
function UIManager:close(widget)
    assert(shown[widget], "attempt to close a stale widget")
    if widget.onFlushSettings then widget:onFlushSettings() end
    if widget.onCloseWidget then widget:onCloseWidget() end
    shown[widget] = nil
end
function UIManager:unschedule(fn) pending[fn] = nil end
function UIManager:nextTick(fn) pending[fn] = true end

local searches, clears = 0, 0
local ReaderHighlight = {
    init = function(self) self._highlight_buttons = {} end,
    showChooseHighlightDialog = function(self, indices)
        if #indices == 1 then return indices[1] end
        UIManager:show(self.chooser)
        return true
    end,
    showHighlightDialog = function(self, index)
        assert(index == 7)
        if self.show_error then error(self.show_error) end
        UIManager:show(self.editor)
        return self.editor
    end,
    onClose = noop,
    onHighlightSearch = function() searches = searches + 1 end,
    clear = function() clears = clears + 1 end,
}
local native = {
    ["apps/reader/modules/readerhighlight"] = ReaderHighlight,
    ["ui/uimanager"] = UIManager,
    ["ui/bidi"] = { mirroredUILayout = noop },
    ["ui/widget/button"] = { icon_width = 32, icon_height = 32 },
    ["ui/widget/buttondialog"] = { new = function(_, dialog)
        dialog.movable = {}
        dialog.buttontable = { buttons_layout = {} }
        dialog.getContentSize = function(self) return self.movable.dimen end
        return dialog
    end },
    ["ui/size"] = {
        border = { window = 3 }, line = { medium = 2 },
        padding = { button = 8, buttontable = 5, default = 6 },
    },
    ["ffi/util"] = { orderedPairs = pairs },
    device = { screen = Screen, getDeviceScreenDPI = function() return 160 end,
        hasClipboard = function() return true end },
    gettext = setmetatable({ pgettext = translate }, { __call = translate }),
    datastorage = { getDataDir = function() return "addons" end },
}
local env
env = setmetatable({
    package = { loaded = native },
    require = function(name) return native[name] or {} end,
    dofile = function(path)
        local file = path:gsub("^addons/patches/kindlehf/", "addons/modules/kindlehf/")
        return setfenv(assert(loadfile(file)), env)()
    end,
    G_reader_settings = { isTrue = function() return true end },
}, { __index = _G })
for _, patch in ipairs({ "action-layout", "dialog-ownership", "highlight-compact" }) do
    setfenv(assert(loadfile("addons/patches/2-" .. patch .. ".lua")), env)()
end
local Windows, Layout = native.kindle_dialog_ownership, native.kindle_action_layout

for _, event in ipairs({ "onFlushSettings", "onCloseWidget" }) do
    local source, failure = {}, {}
    local highlight = setmetatable({ selected_text = source }, { __index = ReaderHighlight })
    highlight:init()
    highlight:onShowHighlightMenu()
    local root = highlight.highlight_dialog
    local icons = {}
    for i, button in ipairs(root.buttons[1]) do icons[i] = button.icon end
    assert(table.concat(icons, ",") == "hl.search,hl.lighten,hl.note,hl.copy,hl.translate,hl.dict",
        table.concat(icons, ","))
    local child, viewer = {}, {}
    local fail = true
    viewer[event] = function() if fail then error(failure) end end
    Windows.show(root, child, "highlight_submenu")
    Windows.show(child, viewer, "highlight_submenu")
    for _, widget in ipairs({ root, child, viewer }) do
        if widget ~= root then Layout.dismissOnViewportChange(widget) end
        widget:onSetRotationMode()
    end
    Screen.rotation = 1 - Screen.rotation
    local before = searches
    local ok, err = pcall(highlight.onHighlightSearch, highlight)
    assert(not ok and err == failure and searches == before)
    assert(highlight.highlight_dialog == root and root.highlight_submenu == child)
    assert(child.highlight_submenu == viewer and highlight.selected_text == source)
    for _, widget in ipairs({ root, child, viewer }) do
        assert(shown[widget] and not Windows.isClosing(widget))
    end

    fail = false
    highlight:onHighlightSearch()
    assert(searches == before + 1 and not next(shown) and not highlight.highlight_dialog)
    assert(not root.highlight_submenu and not child.highlight_submenu)
    highlight:onShowHighlightMenu()
    local replacement = highlight.highlight_dialog
    assert(replacement ~= root and next(pending))
    for fn in pairs(pending) do fn() end
    pending = {}
    assert(shown[replacement] and highlight.highlight_dialog == replacement)
    assert(highlight.selected_text == source and clears == before)
    UIManager:close(replacement)
    assert(clears == before + 1 and not highlight.highlight_dialog and not next(shown))
end
-- Each factory may reuse the same scratch table. Disabled commands stay hidden.
local highlight = setmetatable({ selected_text = {} }, { __index = ReaderHighlight })
highlight:init()
local shared, explanations = {}, 0
local function explain() explanations = explanations + 1 end
highlight._highlight_buttons["90_01_koassistant_quick_define"] = function()
    shared.enabled = false
    return shared
end
highlight._highlight_buttons["90_02_koassistant_explain"] = function()
    shared.enabled, shared.id, shared.callback = true, "explain", explain
    return shared
end
local measure = Layout.measure
Layout.measure = function(button, target)
    if button.text then return target, target end
    return measure(button, target)
end
highlight:onShowHighlightMenu()
Layout.measure = measure
local row = highlight.highlight_dialog.buttons[1]
assert(row[#row].id == "explain", "Disabled Define must not turn Explain into an AI submenu")
assert(shared.text == nil and shared.callback == explain)
local oldAction = row[#row].callback
local panel = highlight.highlight_dialog
Layout.measure = function() return 60, 60 end
highlight:onShowHighlightMenu()
Layout.measure = measure
local current = highlight.highlight_dialog
assert(current ~= panel and not shown[panel] and shown[current])
oldAction()
assert(explanations == 0, "Stale action started a request")
assert(highlight.highlight_dialog == current and shown[current], "Stale AI action closed a newer selection")
-- A child's close callback can synchronously ask for the next selection.
local child = {}
local fail = true
function child:onCloseWidget()
    highlight:onShowHighlightMenu()
    if fail then error("close failed") end
end
Windows.show(current, child, "highlight_submenu")
Layout.measure = function() return 60, 60 end
assert(not pcall(highlight.onHighlightSearch, highlight))
assert(highlight.highlight_dialog == current and shown[current] and shown[child])
local before = searches
fail = false
highlight:onHighlightSearch()
Layout.measure = measure
local latest = highlight.highlight_dialog
assert(latest and latest ~= current and shown[latest] and searches == before)
UIManager:close(latest)
assert(not next(shown), "Reentrant close left a panel on the stack")

assert(loadfile(assert(arg[0]:match("^(.*[/])")) .. "test-reading-adapter/repaint.lua")){
    noop = noop, ReaderHighlight = ReaderHighlight, shown = shown, UIManager = UIManager,
}
