-- Run from the repository root with luajit tools/test-vocab-page-input-contract.lua.
-- Use the real ownership hooks. A closed input fails immediately on a stale read.
local ui = {}
function ui:show(w) w.shown = true end
function ui:isWidgetShown(w) return w.shown == true end
function ui:close(w)
    assert(w.shown, "second close")
    w:onCloseWidget()
    w.shown = false
end

package.loaded["ui/uimanager"] = ui
dofile("addons/patches/2-dialog-ownership.lua")
local ownership = require("kindle_dialog_ownership")
local InputDialog = {}
function InputDialog:new(spec)
    assert(spec.title == "Enter page number" and spec.input_type == "number")
    assert(spec.input_hint == "(1 - 4)" and spec.buttons[1][2].is_enter_default)
    spec.cancel, spec.go = spec.buttons[1][1].callback, spec.buttons[1][2].callback
    function spec:getInputText()
        assert(self.shown and self.keyboard, "read after close")
        return self.text
    end
    function spec:onShowKeyboard(hold)
        assert(self.shown)
        self.keyboard, self.hold = true, hold
    end
    function spec:onCloseWidget()
        self.keyboard = false
    end
    return spec
end

local dependencies = {
    ["ui/uimanager"] = ui, ["ui/widget/inputdialog"] = InputDialog,
    ["ui/font"] = { getFace = function() return {} end },
    gettext = function(text) return text end,
    vocab_windows = { show = ownership.show }, kindle_dialog_ownership = ownership,
}
local loadPanel = assert(loadfile("addons/modules/kindlehf/vocabulary/words-panel.lua"))
setfenv(loadPanel, setmetatable({
    require = function(name) return dependencies[name] or {} end,
}, { __index = _G }))
local bind = loadPanel()
local function open()
    local words = { _view_mode = "list", _list_pages = 4, page = 1, renders = 0 }
    function words:goToPage(page)
        assert(self.shown and self._view_mode == "list")
        self.page, self.renders = page, self.renders + 1
    end
    bind(words, {})
    ui:show(words)
    return words
end

local function enter(words, text, hold)
    words:_showPageInput(hold)
    local dialog = assert(words._words_page_input)
    assert(dialog.shown and dialog.keyboard and dialog.hold == hold)
    dialog.text = text
    return dialog
end

local old = open()
local stale = enter(old, "2")
ui:close(old)
assert(not old._words_page_input and not stale.shown and not stale.keyboard)
stale.go()
assert(old.renders == 0)
old:_showPageInput()
assert(not old._words_page_input)

local words = open()
local first = enter(words, "3", true)
stale.cancel()
stale.go()
assert(words._words_page_input == first and first.keyboard and old.renders == 0)
first.cancel()
local second = enter(words, "")
first.go()
first.cancel()
second.go()
assert(second.shown and second.keyboard and words.renders == 0)
second.text = "2"
second.go()
second.go()
assert(not second.shown and not second.keyboard and not words._words_page_input)
assert(words.renders == 1 and words.page == 2)

for _, invalid in ipairs({"0", "1.5", "5", "bad"}) do
    local dialog = enter(words, invalid)
    dialog.go()
    assert(not dialog.shown and words.page == 2 and words.renders == 1)
end
local replacement = enter(words, "4")
ui:show(old)
local reopened = enter(old, "3")
stale.go()
stale.cancel()
assert(old.renders == 0 and reopened.keyboard)
ui:close(old)
assert(not reopened.keyboard and replacement.keyboard)
replacement.go()
assert(words.page == 4 and words.renders == 2)
ui:close(words)
print("Words page input closes with its owner and rejects retained callbacks")
