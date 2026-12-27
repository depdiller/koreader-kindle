-- Real ReaderUI, ReaderHighlight and UIManager stack operations without SDL.
local core = "runtime/kindlehf-v2025.10/koreader/frontend/"
local Widget = dofile(core .. "ui/widget/eventlistener.lua")
local function noop() end
local function translate(_, text) return text end
local Screen = { getWidth = function() return 600 end, getHeight = function() return 800 end,
    getRotationMode = noop }
local UI = { _window_stack = {}, _dirty = {}, setDirty = noop, _refresh = noop }
local Dialog = Widget:extend{ onGesture = noop, getContentSize = noop }
function Dialog:init()
    self.movable = {}
    local layout = {}
    self.buttontable = { buttons_layout = layout }
    for i, row in ipairs(self.buttons) do
        layout[i] = {}
        for j, spec in ipairs(row) do
            -- ButtonTable resolves taps from the spec but copies holds on construction.
            local hold = spec.hold_callback
            layout[i][j] = {
                callback = function() spec.callback() end,
                hold_callback = hold and function() self.hold_hook = true; hold() end,
            }
        end
    end
end

local imports = {
    ["ui/widget/container/inputcontainer"] = Widget, ["ui/widget/textviewer"] = Widget,
    ["ui/widget/buttondialog"] = Dialog, ["ui/widget/button"] = { icon_width = 32, icon_height = 32 },
    ["ui/uimanager"] = UI, ["ui/bidi"] = { mirroredUILayout = noop },
    ["ui/event"] = { new = function(_, name) return { handler = "on" .. name, args = { n = 0 } } end },
    ["ui/size"] = { border = { window = 3 }, line = { medium = 2 },
        padding = { button = 8, buttontable = 5, default = 6 } },
    device = { screen = Screen, input = {}, getDeviceScreenDPI = function() return 160 end, notifyBookState = noop },
    datastorage = { getDataDir = function() return "addons" end },
    gettext = setmetatable({ pgettext = translate }, { __call = translate }),
    logger = { dbg = noop, warn = noop, info = noop },
    pluginloader = { finalize = noop }, ["document/doccache"] = { serialize = noop },
    readhistory = { updateLastBookTime = noop }, readcollection = { updateLastBookTime = noop },
    ["ui/widget/booklist"] = { setBookInfoCache = noop },
}
local env = setmetatable({
    UIManager = UI, logger = imports.logger, Event = imports["ui/event"], Input = imports.device.input,
    G_reader_settings = { isTrue = function() return true end, flush = noop },
    package = { loaded = imports }, require = function(name) return imports[name] or {} end,
}, { __index = _G })
function env.dofile(path)
    local file = path:gsub("/patches/kindlehf/", "/modules/kindlehf/")
    return setfenv(assert(loadfile(file)), env)()
end
local stream = assert(io.open(core .. "ui/uimanager.lua"))
local source = stream:read("*a")
stream:close()
for _, name in ipairs({ "show", "close", "isWidgetShown", "getTopmostVisibleWidget" }) do
    local method = assert(source:match("function UIManager:" .. name .. "%(.-\nend"))
    setfenv(assert(loadstring(method, name)), env)()
end

local Highlight = env.dofile(core .. "apps/reader/modules/readerhighlight.lua")
imports["apps/reader/modules/readerhighlight"] = Highlight
local Reader = env.dofile(core .. "apps/reader/readerui.lua")
imports["apps/reader/readerui"] = Reader
local original = Reader.onClose
function Reader:onClose(full_refresh)
    self.closes = self.closes + 1
    assert(full_refresh == false)
    original(self, full_refresh)
    return "closed", nil, full_refresh
end
for _, patch in ipairs({ "2-action-layout", "2-dialog-ownership", "2-highlight-compact",
        "24-highlight-nav", "28-reset-scroll-on-input-reset" }) do
    env.dofile("addons/patches/" .. patch .. ".lua")
end
local Windows = imports.kindle_dialog_ownership
local Dialogs = env.dofile("addons/modules/kindlehf/selection/dialogs.lua")

local function book()
    local doc = { file = "same.epub", isEdited = noop, clears = 0 }
    function doc:clearSelection()
        assert(not self.closed, "selection cleared after document release")
        self.clears = self.clears + 1
    end
    function doc:close() self.closed = true end
    local reader = Reader:extend{ document = doc, doc_settings = { flush = noop }, closes = 0 }
    Reader.instance, reader.dialog = reader, reader
    function reader:onCloseDocument()
        self.panel_at_close = UI:isWidgetShown(self.highlight.highlight_dialog)
        self.clears_at_close = doc.clears
    end
    local highlight = Highlight:extend{ ui = reader, dialog = reader, document = doc, calls = 0 }
    function highlight.run() highlight.calls = highlight.calls + 1 end
    highlight._highlight_buttons = {
        ["06_search"] = function() return { callback = highlight.run, hold_callback = highlight.run } end,
    }
    reader:registerModule("highlight", highlight)
    UI:show(reader)
    return reader, highlight
end

local function selectWord(highlight)
    highlight.selected_text, highlight.hold_pos = { text = "word" }, {}
    highlight:onShowHighlightMenu()
    local root = assert(highlight.highlight_dialog)
    return root, root.buttontable.buttons_layout[1][1]
end

local function submenu(highlight, root)
    local child = Dialogs.new({{ { callback = highlight.run } }}, 80)
    Dialogs.submenu(highlight, root, child, {}, false)
    return child
end

local function closeBook(nested)
    local reader, highlight = book()
    local root, command = selectWord(highlight)
    command.callback()
    command.hold_callback()
    assert(highlight.calls == 2 and root.hold_hook, "button hook lost")
    local child, viewer
    if nested then
        child = submenu(highlight, root)
        Dialogs.fullName(child, "Long name", highlight.run)
        viewer = assert(child.highlight_submenu)
    end
    local result, empty, refresh = reader:onClose(false)
    assert(result == "closed" and empty == nil and refresh == false and reader.closes == 1)
    assert(not reader.document and not Reader.instance and highlight.document.closed)
    root.hold_hook = false
    command.callback()
    command.hold_callback()
    if nested then
        child.buttons[1][1].callback()
        viewer.buttons_table[1][2].callback()
        assert(not UI:isWidgetShown(viewer) and not UI:isWidgetShown(child), "orphaned selection submenu")
    end
    assert(highlight.calls == 2, "stale command executed after ReaderUI:onClose")
    assert(not root.hold_hook, "late hold reached the old button")
    assert(not reader.panel_at_close and reader.clears_at_close == 1, "selection reached CloseDocument")
    assert(not highlight.highlight_dialog and not highlight.selected_text and not UI:isWidgetShown(root))
    assert(not Windows.lastChild(reader) and not Windows.isActive(root))
    highlight.selected_text = { text = "late" }
    highlight:onShowHighlightMenu()
    assert(not highlight.highlight_dialog, "late request reopened a closed book")
    local nextReader, nextHighlight = book()
    local nextRoot, nextCommand = selectWord(nextHighlight)
    command.callback()
    nextCommand.callback()
    assert(nextHighlight.calls == 1 and highlight.calls == 2 and Windows.isActive(nextRoot))
    nextReader:onClose(false)
end

local function replacement()
    local reader, highlight = book()
    local first, stale = selectWord(highlight)
    local child = submenu(highlight, first)
    local current = selectWord(highlight)
    assert(not UI:isWidgetShown(first) and not UI:isWidgetShown(child))
    stale.callback()
    first:onGesture({ ges = "hold" })
    child:onTapClose(nil, { pos = { intersectWith = function() return false end } })
    child:onClose()
    assert(Windows.isActive(current) and highlight.calls == 0, "old submenu closed the new selection")
    UI:close(current)
    assert(not Windows.lastChild(reader) and not highlight.highlight_dialog and reader.document.clears == 1)
    reader:onClose(false)
end

local function duringClose()
    local reader, highlight = book()
    local _, command = selectWord(highlight)
    local other = Widget:new()
    function other:onCloseWidget()
        command.callback()
    end
    Windows.show(reader, other)
    function reader:onCloseDocument()
        highlight.selected_text = { text = "late" }
        highlight:onShowHighlightMenu()
        self.reopened = highlight.highlight_dialog ~= nil
    end
    reader:onClose(false)
    assert(not reader.reopened and highlight.calls == 0, "selection accepted input during teardown")
end

local function retry()
    local reader, highlight = book()
    local root, command = selectWord(highlight)
    local child = submenu(highlight, root)
    local problem = {}
    function child:onFlushSettings() error(problem) end
    local ok, err = pcall(reader.onClose, reader, false)
    assert(not ok and err == problem and reader.closes == 0, "close skipped a failing submenu")
    assert(reader.document and highlight.highlight_dialog == root and Windows.isActive(child))
    command.callback()
    assert(highlight.calls == 1, "failed close disabled the still-visible menu")
    child.onFlushSettings = nil
    reader:onClose(false)
    assert(reader.closes == 1 and not UI:isWidgetShown(root) and not UI:isWidgetShown(child))
end

local function fromNote()
    local reader, highlight = book()
    local note = Widget:new()
    Windows.show(reader, note)
    local toolbar = Widget:new{ name = "edit_highlight_dialog" }
    Windows.show(note, toolbar)
    local root = selectWord(highlight)
    assert(Windows.ownerOf(root) == note and Windows.lastChild(reader) == note)
    Windows.close(toolbar)
    assert(Windows.isActive(root))
    Windows.close(note)
    assert(not highlight.highlight_dialog and not Windows.lastChild(reader))
    reader:onClose(false)
end

local failures = {}
local function check(name, run, ...)
    UI._window_stack = {}
    local sibling = Widget:new()
    UI:show(sibling)
    local ok, err = pcall(run, ...)
    if not ok then
        failures[#failures + 1] = name .. ": " .. tostring(err)
    else
        assert(#UI._window_stack == 1 and UI:isWidgetShown(sibling), "wrong remaining windows")
    end
end
check("selection", closeBook, false)
check("nested", closeBook, true)
check("replacement", replacement)
check("during close", duringClose)
check("retry", retry)
check("book note", fromNote)
assert(#failures == 0, table.concat(failures, "\n"))
print("ReaderUI selection close, stale actions, replacement, retry and note ownership passed")
