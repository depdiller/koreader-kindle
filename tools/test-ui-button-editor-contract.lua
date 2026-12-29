-- Native KOReader buttons and dialogs with simulated display, text metrics and settings.
package.path = "runtime/kindlehf-v2025.10/koreader/frontend/?.lua;" .. package.path
local loaded = package.loaded
local function no() return false end
for _, name in ipairs({ "dbg", "logger", "ffi/blitbuffer", "ffi/utf8proc", "ffi/util", "libs/libkoreader-lfs",
        "ffi/sha2", "gettext", "ui/time", "depgraph" }) do
    loaded[name] = {}
end
loaded.dbg.guard, loaded.logger.warn = no, no
loaded["ffi/util"].orderedPairs = pairs
setmetatable(loaded.gettext, { __call = function(_, label) return label end })
local w, h, dpi, advance, current, store, reject, max_height
local screen = {
    getWidth = function() return w end, getHeight = function() return h end,
    scaleBySize = function(_, x) return math.ceil(x * math.min(w, h) / 600) end,
    getRotationMode = function() return w > h and 1 or 0 end,
    getSize = function() return { w = w, h = h } end,
}
loaded.device = { screen = screen, getDeviceScreenDPI = function() return dpi end,
    hasKeys = no, hasDPad = no, hasExitOptions = no, isTouchDevice = function() return true end }
loaded.datastorage = { getDataDir = function() return "addons" end }
loaded["ui/bidi"] = { mirroredUILayout = no }
loaded["ui/font"] = { getFace = function(_, name, size)
    return { size = screen:scaleBySize(size or (name == "infofont" and 24 or 22)) }
end }
local Widget = require("ui/widget/widget")
local Label = Widget:extend{ free = no, isTruncated = no, getBaseline = function() return 16 end }
function Label:init()
    local size = self.face and self.face.size or 0
    local text, breaks = (self.text or ""):gsub("\n", "")
    self.dimen = { w = self.width or math.ceil(#text * (advance or size * 0.53)),
        h = self.height or math.ceil((breaks + 1) * size * 1.3) }
end
loaded["ui/widget/textwidget"], loaded["ui/widget/textboxwidget"], loaded["ui/widget/iconwidget"] = Label, Label, Label
local Parent = { shown = true }
local manager = { setDirty = no, unschedule = no, nextTick = function(_, fn) fn() end }
function manager:isWidgetShown(widget) return widget.shown end
function manager:show(widget)
    if widget.text then self.notice = widget.text return end
    assert(not current)
    current, widget.shown = widget, true
    local frame = widget.movable[1]:getSize()
    assert(frame.h <= h and frame.w <= w and not widget.cropping_widget, widget.title)
    max_height = math.max(max_height, frame.h)
    local minimum = math.ceil(9.6 * dpi / 25.4)
    for _, row in ipairs(widget.buttontable.buttons_layout) do
        local total = 0
        for _, b in ipairs(row) do
            local size = b:getSize()
            assert(size.w >= minimum and size.h >= minimum, b.text or b.icon)
            total = total + size.w
        end
        assert(total + (#row - 1) * widget.buttontable.sep_width <= widget.buttontable.width)
    end
end
function manager:close(widget)
    assert(widget == current)
    widget:onCloseWidget()
    current, widget.shown = nil, false
end
loaded["ui/uimanager"] = manager
G_defaults = { readSetting = function() return 32 end }
G_reader_settings = {
    readSetting = function() return store end,
    isFalse = function(_, key) return key == "flash_ui" end,
    saveSetting = function(_, _, value)
        if reject then return false end
        store = value
    end,
}
local function menu(name)
    local order = require("ui/elements/" .. name .. "_menu_order")
    local sorter = require("ui/menusorter")
    return { ui = Parent, order = order, setUpdateItemTable = function(self)
        local items = { ["KOMenu:menu_buttons"] = {}, setting = {}, taps_and_gestures = {}, navigation = {}, gesture_manager = {} }
        self.tab_item_table = self.tabs or sorter:sort(items, order)
    end }
end
local source = dofile
function dofile(path)
    return source((path:gsub("^addons/patches/kindlehf/", "addons/modules/kindlehf/")))
end
local function get(id) return assert(current:getButtonById(id), current.title .. " missing " .. id) end
local function press(...)
    for _, id in ipairs({ ... }) do
        local b = get(id)
        assert(b.enabled and b:onTapSelectButton(), id)
    end
end
local function scenario()
    local reader, files = menu("reader"), menu("filemanager")
    loaded["apps/reader/modules/readermenu"] = reader
    loaded["apps/filemanager/filemanagermenu"] = files
    store, max_height = nil, 0
    for name in pairs(loaded) do
        if name:match("^ui/widget/") and not name:match("widget$") then loaded[name] = nil end
    end
    loaded["ui/widget/notification"] = { new = function(_, item) return item end }
    loaded.kindle_button_layouts, loaded["ui/size"] = nil, nil
    dofile("addons/patches/2-action-layout.lua")
    dofile("addons/patches/2-button-editor.lua")
    assert(not loaded.kindle_button_editor.open("dict", Parent))
    dofile("addons/patches/2-button-layouts.lua")
    dofile("addons/patches/2-dialog-ownership.lua")
    local api, Editor = loaded.kindle_button_layouts, loaded.kindle_button_editor
    local function open(owner, ...)
        Editor.open(owner, Parent)
        press(...)
    end
    for _, target in ipairs({ reader, files }) do
        local moved = {}
        target.tabs = { { id = "setting" }, { id = "tools", { id = "taps_and_gestures", sub_item_table = moved } } }
        target:setUpdateItemTable()
        assert(#target.tab_item_table[1] == 0 and #moved == 1 and #moved[1].sub_item_table == 6)
        target.tabs = nil
        target.order["KOMenu:disabled"] = { "kindlehf_button_layouts" }
        target:setUpdateItemTable()
        assert(#target.tab_item_table[1] == 2 and #target.tab_item_table[1][1].sub_item_table == 1)
        target.order["KOMenu:disabled"] = nil
        target:setUpdateItemTable()
        target.tabs = target.tab_item_table
        target:setUpdateItemTable()
        local settings = target.tab_item_table[1]
        local gestures = settings[1].sub_item_table
        assert(#settings == 2 and #gestures == 2 and gestures[1].id == "gesture_manager")
        assert(gestures[2].text == "Button layouts" and #gestures[2].sub_item_table == 6)
    end
    local choices = reader.tab_item_table[1][1].sub_item_table[2].sub_item_table
    choices[6].callback()
    press("showPin", "cancel", "back", "cancel", "discard")
    choices[1].callback()
    assert(not api.get().showPin and not get("apply").enabled)
    assert(current.buttontable.container[1][1][1].text == "Bottom bar" and not get("prev_dict").enabled)
    press("pinned")
    local height = current.movable[1]:getSize().h
    assert(not get("both").enabled and not current:getButtonById("clearTap"))
    press("showPin", "text", "trans", "showPin", "showPin")
    assert(not get("icon").enabled and not get("text").enabled and current.movable[1]:getSize().h == height)
    press("both")
    assert(get("text").label_container[1][1].checked)
    press("done", "add", "add_word", "earlier")
    assert(current.buttons[1][2].id == "edit_word" and current.buttons[1][2].selected)
    press("appearance", "gestures", "done", "preview")
    assert(get("sample_word").text == "Copy definition")
    press("sample_word")
    assert(manager.notice:match("Copy definition"))
    assert(get("sample_word"):onHoldSelectButton() and get("sample_word"):onHoldReleaseSelectButton())
    assert(manager.notice:match("Copy word"))
    press("original")
    assert(not current:getButtonById("sample_word") and not current:getButtonById("switch"))
    press("draft", "switch", "more", "back", "switch", "edit", "cancel", "back")
    assert(not store)
    if dpi == 300 then
        local before = current
        w, h = h, w
        current:onScreenResize()
        assert(current ~= before and get("apply").enabled)
        w, h = h, w
        current:onSetRotationMode()
    end
    local stale = get("apply").callback
    assert(get("apply"):onHoldSelectButton() and not store)
    reject = true
    press("apply")
    assert(current.title:match("Could not save") and not store)
    reject = false
    press("back", "apply")
    assert(not current and store.showPin and store.switchStyle == "text")
    assert(store.layouts.dict.a[1] == "word" and store.layouts.dict.definition)
    open("pin", "trans", "apply")
    Editor.open("dict", Parent)
    stale()
    press("undo", "apply")
    assert(store.switchStyle == "icon" and store.channels == "trans" and not api.custom("dict"))
    open("book", "edit_note", "move_b", "done", "flip", "preview", "edit", "apply")
    assert(store.layouts.book.flip and store.layouts.book.b[1] == "note")
    open("article", "edit_save")
    assert(not current:getButtonById("move_a") and not current:getButtonById("remove"))
    press("move_m", "done", "more", "edit_save", "done", "preview", "more", "back", "edit", "apply")
    open("clip", "edit_lookup")
    assert(not current:getButtonById("move_m"))
    press("appearance", "appearance", "done")
    assert(not get("apply").enabled)
    press("edit_lookup", "appearance", "done", "edit_note", "appearance", "done")
    dofile("tools/ui/pinned-layouts/editor.lua")(press, get, store, function() return current end, advance)
    press("edit_copy", "appearance", "done", "preview")
    local native = w - screen:scaleBySize(30) - 2 * require("ui/size").padding.default
    assert(current.buttontable.width == native and get("cancel_selection").text == "Cancel selection")
    if w > h then assert(get("sample_save") and not current:getButtonById("more"))
    else press("more", "sample_save", "back") end
    press("original")
    assert(get("cancel_selection") and get("sample_save") and not current:getButtonById("more"))
    press("draft", "edit", "edit_note", "move_m", "done", "preview", "edit", "apply")
    assert(api.custom("clip") and api.custom("article") and api.custom("book"))
    open("dict", "add", "add_find", "move_b", "done", "edit_find", "remove", "undo")
    press("edit_find", "move_m", "done", "edit_find", "done", "edit_vocab", "move_m", "done")
    press("add", "add_highlight", "move_m", "done", "add", "add_word", "move_m", "done")
    current:onClose()
    press("discard")
    assert(not current and not api.custom("dict"))
    open("book", "reset", "confirm", "undo", "reset", "confirm", "apply")
    assert(not api.custom("book") and api.custom("clip"))
    Editor.open("book", Parent)
    for _, action in ipairs({ "find", "highlight", "note", "copy", "translate" }) do
        press("edit_" .. action, "move_b", "done")
    end
    press("flip", "preview", "edit", "cancel", "discard")
    files.tab_item_table[1][1].sub_item_table[2].sub_item_table[1].callback()
    press("pinned", "showPin", "both", "done", "edit_vocab", "appearance", "done", "preview")
    assert(get("sample_vocab").icon == "hl.vocab" and get("switch").icon == "hl.translate")
    press("switch")
    assert(get("switch").icon == "hl.dict")
    press("original")
    assert(get("sample_vocab").text == "Add to Vocabulary" and not get("apply").enabled)
    assert(not store.showPin and not api.custom("dict"))
    press("draft", "apply")
    assert(store.showPin and api.custom("dict") and not Parent._kindle_layout_editor)
    open("trans", "pinned", "trans", "done", "preview")
    assert(get("more") and not current:getButtonById("switch") and not current:getButtonById("status"))
    assert(current.buttons[3][1].label_padding == math.ceil(loaded.kindle_action_layout.target() / 4))
    press("apply")
    open("dict", "preview")
    assert(not current:getButtonById("switch"))
    press("edit", "pinned", "showPin", "done", "apply")
    open("trans", "undo", "apply")
    assert(store.channels == "both" and not store.showPin and api.custom("dict"))
    store.clearTap = false
    open("pin", "showPin", "apply")
    assert(store.showPin and not store.clearTap and api.custom("dict"))
    open("trans", "pinned", "showPin", "done")
    store.switchStyle = "text"
    press("apply")
    assert(current.title:match("Settings changed") and store.showPin)
    press("back", "cancel", "discard")
    print(("Button editor: %dx%d at %d dpi passed, tallest dialog %d px"):format(w, h, dpi, max_height))
end
for _, profile in ipairs({ { 600, 800, 160 }, { 600, 800, 160, 10 }, { 628, 800, 160, 8 }, { 1272, 1696, 300 }, { 1696, 1272, 300 } }) do
    w, h, dpi, advance = unpack(profile)
    scenario()
end
