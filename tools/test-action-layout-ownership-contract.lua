-- Check a moving PDF range and callbacks retained across successive menus.
-- Patch code and command factories are real. No renderer, clipboard or database.
local function noop() end
local function second(_, value) return value end
local function dialog(_, spec)
    spec.getButtonById = function() return { dimen = {} } end
    return spec
end
local ui = {
    show = function(_, w) w.shown = true end,
    close = function(_, w)
        if w.onCloseWidget then w:onCloseWidget() end
        w.shown = false
    end,
    isWidgetShown = function(_, w) return w.shown end,
}
local copies, writes, opened, highlights, translated = 0, 0, 0, 0, {}
local expected_source = "original"
local p = {
    datastorage = { getDataDir = function() return "addons" end },
    device = {
        hasClipboard = function() return false end,
        screen = { scaleBySize = second, getWidth = function() return 600 end },
    },
    ["ui/widget/buttondialog"] = { new = dialog },
    ["ui/uimanager"] = ui,
    ["ui/size"] = { margin = { default = 3 }, border = { window = 3 }, padding = { button = 8 }, line = { medium = 2 } },
    kindle_action_layout = {
        measure = function() return 70 end, target = function() return 61 end,
        menuFrameWidth = function() return 20 end, selectionSideMargin = function() return 18 end,
        toolbarRows = function(items) return { items } end, fit = function() return true end,
        attach = noop, attachTitleMenu = noop, textSelection = noop, installWrappedLabels = noop,
    },
    gettext = setmetatable({ pgettext = second }, { __call = second }),
    util = { trim = tostring },
    vocab_notes = {
        getCards = function() return { {} } end,
        openCard = function() opened = opened + 1 end,
    },
    vocab_selection = function(word, text, _, _, options)
        assert(word == "silver" and text == "metal" and options.entry.source == expected_source)
        writes = writes + 1
    end,
}
local config
local env = setmetatable({
    package = { loaded = p }, require = function(name) return p[name] or {} end,
    G_reader_settings = { readSetting = function() return config end },
}, { __index = _G })
function env.dofile(path)
    path = path:gsub("^addons/patches/kindlehf/", "addons/modules/kindlehf/")
    return setfenv(assert(loadfile(path)), env)()
end
local function module(name) return env.dofile("addons/modules/kindlehf/" .. name .. ".lua") end
for _, patch in ipairs{ "2-dialog-ownership", "2-button-layouts", "2-layout-actions" } do
    env.dofile("addons/patches/" .. patch .. ".lua")
end
local Actions, Windows = p.kindle_layout_actions, p.kindle_dialog_ownership
config = p.kindle_button_layouts.defaults()
config.showPin = true
config.layouts.dict.a = { "vocab", "highlight" }
config.layouts.book.a = { "lookup", "find", "highlight", "note", "copy" }
config.layouts.book.m = { "translate" }
config.layouts.trans.m = { "details", "both", "note", "original" }

local function pdf(source)
    local selection = { text = "silver", pos0 = { page = 1, x = 10, y = 8 }, pos1 = { page = 1, x = 40, y = 8 } }
    local book = { selected_text = selection }
    function book:saveHighlight()
        highlights = highlights + 1
        assert(self.selected_text == selection)
    end
    local view = {
        shown = true, word = "silver", results = { { definition = "metal" } }, dict_index = 1,
        ui = { document = {}, highlight = book }, highlight = book, _book_selection = selection,
        button_table = { getButtonById = noop }, updateVocabularyStatus = noop,
        vocabulary_lookup_context = { entry = { word = "silver", source = source } },
    }
    view._pin_session = { view = view }
    local raw = { { { id = "highlight", callback = function() view.save_highlight = true end } } }
    module("vocabulary/storage/dictionary-action")(nil, view, raw)
    local groups = module("lookup/dictionary-toolbar").group(raw, 1)
    local row = Actions.dictionary(view, raw, groups, nil, 560)[1]
    row[2].callback()
    return view, row[1], selection
end
local function movedRange(source)
    for _, pos in ipairs{ "pos0", "pos1" } do
        for _, field in ipairs{ "page", "x", "y" } do
            local view, button, range = pdf(source)
            range[pos][field] = 25
            button.callback()
            button.hold_callback()
            view:_layout_highlight(true)
            view:_layout_sync()
            button.callback()
            assert(writes == 0 and opened == 0 and highlights == 0 and not view.save_highlight)
        end
    end
    local view, button = pdf(source)
    view.word = "key"
    view.results = { { definition = "unlock" } }
    view:_layout_sync()
    button.callback()
    button.hold_callback()
    assert(writes == 0 and opened == 0)
end

local function testPDF()
    movedRange("original")
    movedRange(nil) -- No fingerprint available for this document.
    expected_source = nil
    local plain, save = pdf(nil)
    plain.results = { { definition = "metal" } }
    plain:_layout_sync()
    save.callback()
    assert(writes == 1)
    writes, expected_source = 0, "original"
    local view, button = pdf("original")
    view.highlight.selected_text = nil
    button.callback()
    button.hold_callback()
    local nextRange = { text = "key" }
    view.highlight.selected_text = nextRange
    view:_layout_highlight(true)
    assert(writes == 1 and opened == 1 and highlights == 1 and view.highlight.selected_text == nextRange)
end

local function testBook()
    local book = { _highlight_buttons = {} }
    module("selection/commands").install(book._highlight_buttons)
    function book:translate(index) translated[#translated + 1] = { index, self.selected_text.text } end
    local function present(index, range)
        book.selected_text = range
        local spec = book._highlight_buttons["03_translate"](book, index)
        spec.id = "translate_selection"
        local rows = Actions.rows("book", { { spec } }, book)
        local panel = dialog(nil, { buttons = rows, shown = true })
        book.highlight_dialog = panel
        return rows[1][1].callback, panel
    end
    local first, panel = present(1, { text = "first" })
    ui:close(panel)
    local range = { text = "second" }
    local secondMenu, secondPanel = present(2, range)
    first()
    assert(not secondPanel.highlight_submenu)
    ui:close(secondPanel)
    local current, last = present(3, range)
    secondMenu()
    assert(not last.highlight_submenu)
    current()
    last.highlight_submenu.buttons[1][1].callback()
    assert(#translated == 1 and translated[1][1] == 3 and translated[1][2] == "second")
end

local function testTranslation()
    local Dock, Commands = module("lookup/translation-dock"), module("lookup/translation-commands")
    local context = { original = "key", translation = "answer", details = "extra" }
    local view = { shown = true, width = 550, context = context, scroll_text_w = {} }
    function view:showChild(child) Windows.show(self, child, "child") end
    local function open()
        local actions = Commands.menu(context, {
            copy = function(text)
                assert(text == "key\n\nanswer + extra")
                copies = copies + 1
            end,
            full_text = function() return "answer + extra" end, settings = noop,
        }, p.gettext)
        Dock.showActions(view, actions)
        return view.child.buttons[1][1].callback
    end
    local old = open()
    Windows.close(view.child)
    old()
    local current = open()
    old()
    assert(copies == 0 and view.child.shown)
    current()
    current()
    assert(copies == 1 and not view.child)
end

local failures = 0
for name, run in pairs{ PDF = testPDF, Book = testBook, Translation = testTranslation } do
    local ok, err = pcall(run)
    print(name, ok and "OK" or err)
    if not ok then failures = failures + 1 end
end
assert(failures == 0)
