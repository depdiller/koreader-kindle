-- Run from the repository root with luajit tools/test-action-custom-layout-contract.lua.
-- Real layout, ownership, command and source modules. Only device services,
-- geometry, persistence and the final Vocabulary write are replaced.
local function noop() end
local function second(_, value) return value end
local function trigger() return { dimen = {} } end
local function dialog(_, popup)
    popup.getButtonById = trigger
    return popup
end
local stored, copied, saved, opened, clipboard = nil, nil, nil, nil, true
local function copy(text) copied = text end
local function save(word, text, reader, source, options)
    saved = { word = word, text = text, reader = reader, source = source, options = options }
end
local ui = {
    show = function(_, w) w.shown = true end,
    close = function(_, w)
        if w.onCloseWidget then w:onCloseWidget() end
        w.shown = false
    end,
    isWidgetShown = function(_, w) return w.shown end,
}
local screen = {
    scaleBySize = second,
    getWidth = function() return 600 end,
    getHeight = function() return 800 end,
}
local dict, buttons = { update = noop }, { init = noop }
dict.__index = dict
local p = {
    device = {
        hasClipboard = function() return clipboard end, input = { setClipboardText = copy },
        screen = screen, getDeviceScreenDPI = function() return 160 end, isTouchDevice = function() return true end,
    },
    datastorage = { getDataDir = function() return "addons" end },
    gettext = setmetatable({ pgettext = second }, { __call = second }),
    logger = { info = noop, warn = noop },
    util = { trim = tostring, cleanupSelectedText = tostring },
    ["ui/widget/buttondialog"] = { new = dialog, onCloseWidget = noop },
    ["ui/widget/notification"] = { new = second },
    ["ui/widget/dictquicklookup"] = dict,
    ["ui/widget/buttontable"] = buttons,
    ["ui/uimanager"] = ui,
    ["ui/bidi"] = { mirroredUILayout = noop },
    ["ui/size"] = {
        line = { medium = 2 }, border = { window = 3 }, margin = { default = 2 },
        padding = { small = 4, default = 5, button = 8, buttontable = 5, large = 8 },
    },
    vocab_selection = save,
    vocab_notes = {
        getCards = function(word) return word == "silver" and { {} } or {} end,
        openCard = function(word) opened = word end,
    },
}
local env = setmetatable({
    package = { loaded = p },
    G_reader_settings = {
        readSetting = function() return stored end,
        saveSetting = function(_, _, value) stored = value end,
    },
    require = function(name) return p[name] or {} end,
}, { __index = _G })
function env.dofile(path)
    path = path:gsub("^addons/patches/kindlehf/", "addons/modules/kindlehf/")
    return setfenv(assert(loadfile(path)), env)()
end
local function module(name) return env.dofile("addons/modules/kindlehf/" .. name .. ".lua") end
for _, patch in ipairs{ "2-action-layout", "2-dialog-ownership", "2-button-layouts", "2-layout-actions", "21-tidy-dict" } do
    env.dofile("addons/patches/" .. patch .. ".lua")
end
local Layout, Settings, Actions = p.kindle_action_layout, p.kindle_button_layouts, p.kindle_layout_actions
Layout.attach, Layout.attachTitleMenu = noop, noop
Layout.measure = function(button, target)
    return math.max(target, #(button.text or "") * 7 + 18), target - 10
end
local function find(rows, id)
    for _, row in ipairs(rows) do
        for _, b in ipairs(row) do
            if b.id == id or b.layout_id == id then return b end
        end
    end
end
local draft = Settings.defaults()
local groups = draft.layouts
for owner in pairs(groups) do
    local raw = { { { callback = noop } } }
    assert(not Actions.custom(owner) and Actions.rows(owner, raw) == raw)
end
assert(stored == nil)
groups.dict.a, groups.dict.b, groups.dict.m = { "vocab" }, { "word" }, { "highlight", "find" }
groups.dict.icons, groups.dict.definition = { "word" }, true
groups.book.a, groups.book.b = { "lookup" }, { "highlight", "note", "find", "translate" }
groups.book.m, groups.book.flip = { "copy" }, true
groups.article.a, groups.article.b, groups.article.m = { "lookup" }, { "copy" }, { "save", "note" }
groups.trans.a, groups.trans.m = { "translation", "original" }, { "details", "both", "note" }
groups.clip.a, groups.clip.icons, groups.clip.m = { "lookup", "copy" }, { "copy" }, { "note", "save" }
assert(Settings.apply(draft))

local range = { text = "key", pos0 = "a", pos1 = "b" }
local book = { selected_text = range, _highlight_buttons = {} }
local reader = { highlight = book, document = {} }
p["apps/reader/readerui"] = { instance = reader }
local view = setmetatable({
    shown = true, ui = reader, highlight = book, dict_index = 1, word = "silver",
    results = { { definition = "metal" }, { definition = "unlock" } },
    vocabulary_lookup_context = { entry = { word = "silver", source = "p0" } },
    button_table = { getButtonById = trigger, button_by_id = {} },
    dict_frame = { dimen = { x = 0, w = 600 } }, dict_title = {}, lookup_word_text = {},
}, dict)
local raw = { {
    { id = "prev_dict", hold_callback = noop }, { id = "next_dict" },
    { id = "search", enabled = false }, { id = "highlight", text = "Highlight", callback = function()
        local cell = view.button_table.button_by_id.highlight
        cell:setText("Unhighlight")
        cell:refresh()
    end },
    { compact_label = "Ask", id = "assistant", callback = noop },
} }
module("vocabulary/storage/dictionary-action")(nil, view, raw)
local bar = { zero_sep = true, show_parent = view, buttons = raw, width = 560 }
buttons.init(bar)
local rows = bar.buttons
assert(find(rows, "prev_dict").hold_callback == noop and find(rows, "next_dict") and find(rows, "assistant"))
assert(rows[1][1].icon == "hl.copy" and not rows[1][1].text)
rows[1][1].callback()
assert(copied == "metal")
rows[1][1].hold_callback()
assert(copied == "silver")
local vocab = find(rows, "vocabulary")
local stale, hold = vocab.callback, vocab.hold_callback
hold()
stale()
assert(opened == "silver" and saved.options.entry.source == "p0" and saved.text == "metal")
view.word, view.dict_index, saved = "key", 2, nil
view:update()
vocab.callback()
assert(not saved and not view._vocabulary_saved)
for _, source in ipairs{ "p1", "p2" } do
    view.vocabulary_lookup_context = { entry = { word = "key", source = source } }
    view:update()
    saved, opened = nil, nil
    stale()
    hold()
    assert(not saved and not opened and not view._vocabulary_saved)
    stale, hold = vocab.callback, vocab.hold_callback
    stale()
    assert(saved.word == "key" and saved.text == "unlock" and saved.options.entry.source == source)
end
saved, view.dict_index = nil, 1
view:update()
stale()
assert(not saved)
vocab.callback()
assert(saved.word == "key" and saved.options.entry.source == "p2" and saved.text == "metal")
range.pos1, saved = "moved", nil
vocab.callback()
assert(not saved)
range.pos1 = "b"
find(rows, "layout_more").callback()
local menu = view._layout_more.buttons
assert(find(menu, "search").enabled == false)
find(menu, "highlight").callback()
assert(not view._layout_more and not view.button_table.button_by_id.highlight)

local next_range = { text = "next" }
view.save_highlight, book.selected_text = true, next_range
function book:saveHighlight() assert(self.selected_text == range) end
view:_layout_highlight(true)
assert(not view.save_highlight and book.selected_text == next_range)
book.selected_text = range
local factories = module("selection/commands")
factories.install(book._highlight_buttons)
local function collect(owner, index, labels)
    return factories.collect(owner, index, module("selection/actions"), labels, {})
end
module("selection/toolbar")({
    new = function(items) return dialog(nil, { buttons = items }) end,
    show = function(owner, _, popup)
        owner.highlight_dialog = popup
        ui:show(popup)
    end,
}, {}, noop, collect)(book)
local popup = book.highlight_dialog
assert(popup.buttons[1][1].enabled == false and find(popup.buttons, "lookup").icon == "hl.dict")
find(popup.buttons, "layout_more").callback()
find(popup.highlight_submenu.buttons, "copy").callback()
assert(copied == "key" and popup.shown and not popup.highlight_submenu)

local Selection = module("lookup/selection")
local commands = module("lookup/dictionary-selection").commands({
    word = "key", text = "fragment", reader = reader, entry = view.vocabulary_lookup_context.entry,
}, {
    save = save, source = function() return range end, current = function() return true end,
    popup = function() return view._definition_popup end, copy = copy,
})
local icons, labels = Selection.buttons(commands, Layout, p.gettext)
popup = module("lookup/dictionary-buttons").definition(view, {}, { x = 80, y = 30 }, icons, labels)
p.kindle_dialog_ownership.show(view, popup, "_definition_popup")
find(popup.buttons, "layout_more").callback()
local old = find(popup._layout_more.buttons, "save").callback
old()
assert(saved.text == "fragment" and saved.options.owner == popup and saved.options.entry.source == "p2")
saved = nil
old()
assert(not saved and popup.shown)

local Source, Dock = module("lookup/source"), module("lookup/translation-dock")
local Commands = module("lookup/translation-commands")
local context = Source.translationContext("key", "key", reader, true)
context.translation, context.details = "answer", "extra"
local trans = {
    context = context, text = "answer + extra", shown = true, width = 590, button_padding = 5,
    button_table = view.button_table, scroll_text_w = {}, showChild = function(_, child) ui:show(child) end,
}
rows = Dock.rows(trans, Commands, copy)
find(rows, "original").callback()
assert(copied == "key" and not find(rows, "both"))
local actions = Commands.menu(context, { copy = copy, full_text = function() return trans.text end, settings = noop }, p.gettext)
menu = Actions.translationMenu(trans, actions)
menu[1].callback()
assert(copied == "key\n\nanswer + extra" and #menu == 3)
trans.selected_translation = "part"
function trans:selectionActions()
    return Selection.buttons(Commands.selection(context, self.selected_translation, {
        reader = function() return reader end, owner = self, source = Source.vocabularySelection,
        save = save, copy = clipboard and copy, clear = noop, lookup = noop,
    }), Layout, p.gettext)
end
rows = Dock.rows(trans, Commands, copy)
assert(find(rows, "copy").icon and find(rows, "lookup").text and find(rows, "cancel_selection"))
find(rows, "layout_more").callback()
find(trans.child.buttons, "save").callback()
assert(saved.text == "part" and saved.source == range and saved.options.definition_kind == "translate")
clipboard, book.selected_text = false, nil
rows = Dock.rows(trans, Commands, copy)
assert(not find(rows, "layout_more") and not find(rows, "copy"))
trans.selected_translation = nil
assert(Dock.rows(trans, Commands, copy)[1][1].text == "Close")
print("Five custom button layouts: OK")
