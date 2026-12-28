-- Run patch 22 against the real lookup actions and ownership callbacks.
-- Only the window host, renderer, Pin controller and service are local fakes.
package.path = "runtime/kindlehf-v2025.10/koreader/frontend/?.lua;" .. package.path
local loaded = package.loaded
local Widget = require("ui/widget/widget")
local function noop() end
local function yes() return true end
local function identity(v) return v end
local function size() return 61 end
local function span(text, line)
    return { text = text, pos0 = line, pos1 = line + 1 }
end

local live = { document = {}, highlight = {}, dictionary = {} }
local highlight = live.highlight
function highlight:clear() self.selected_text = nil end

local ui = { messages = {}, views = {} }
function ui:isWidgetShown(w) return w.shown end
function ui:show(w)
    w.shown = true
    if w.vocabulary_lookup_context then return end
    local list = w.context and self.views or self.messages
    list[#list + 1] = w
end
function ui:close(w)
    if w.onCloseWidget then w:onCloseWidget() end
    w.shown = false
end

local reader = { instance = live }
local clipboard, saved
loaded["apps/reader/readerui"] = reader
loaded["ui/uimanager"] = ui
loaded.device = {
    hasClipboard = yes, isTouchDevice = yes,
    screen = { getHeight = function() return 800 end },
    input = { setClipboardText = function(text) clipboard = text end },
}
loaded["ui/widget/textviewer"] = Widget:extend{ onCloseWidget = noop }
loaded["ui/widget/textboxwidget"] = { PTF_HEADER = "#", PTF_BOLD_START = "<", PTF_BOLD_END = ">" }
for _, name in ipairs{ "infomessage", "notification", "buttondialog", "buttontable", "titlebar", "scrolltextwidget" } do
    loaded["ui/widget/" .. name] = Widget
end
loaded["ui/gesturerange"], loaded["ui/font"], loaded["ui/size"] = {}, {}, {}
loaded["ffi/util"] = { template = function(_, a, b) return a .. (b or "") end }
loaded.datastorage = { getDataDir = function() return "addons" end }
loaded.gettext, loaded.util, loaded.logger = identity, { cleanupSelectedText = identity }, {}
loaded.kindle_action_layout = { fit = yes, selectionIcon = identity, target = size }
loaded.vocab_windows = {}
loaded.vocab_selection = function(word, text, owner, source, options)
    assert(word == "tide" and text == "marea" and owner == live and source == highlight.selected_text)
    saved = options
end

local requests, offline, deferred, during = 0
local translator = {
    getLanguageName = function(_, lang) return lang end,
    getSourceLanguage = function() return "en" end,
    getTargetLanguage = function() return "es" end,
}
function translator:loadPage(text, target, source)
    assert(source == "en" and target == "es")
    requests = requests + 1
    return { { { text == "tide" and "marea" or "el faro" } }, [3] = source }
end
loaded["ui/translator"] = translator
loaded["ui/network/manager"] = {
    willRerunWhenOnline = function(_, run)
        if offline then deferred = run end
        return offline
    end,
}
loaded["ui/trapper"] = {
    wrap = function(_, run) run() end,
    dismissableRunInSubprocess = function(_, run)
        local result = run()
        if during then return during(result) end
        return true, result
    end,
}

dofile("addons/patches/2-dialog-ownership.lua")
local function module(path)
    if path:match("translation%-original.lua$") then return {} end
    local result = dofile((path:gsub("^addons/patches/kindlehf/", "addons/modules/kindlehf/")))
    if path:match("translation%-view.lua$") then
        -- Exercise the real view callbacks without measuring text or painting.
        function result:init()
            self.width, self.button_padding = 600, 4
            self.rows = self:makeDockRows()
        end
    end
    return result
end
local loadPatch = assert(loadfile("addons/patches/22-translator-highlight.lua"))
setfenv(loadPatch, setmetatable({ dofile = module }, { __index = _G }))()
local request = loaded.kindle_pin_translation.request
local tide, phrase = span("tide", 1), span("the lighthouse", 2)
local config = { showPin = false, channels = "both" }
local session, attaches, detaches = nil, 0, 0
loaded.kindle_button_layouts = { get = function() return config end }
loaded.kindle_pin = {
    current = function(r) if r == live then return session end end,
    cancel = function(r, ticket) assert(r == live and ticket == session.pending) session.pending = nil end,
    attach = function(view, r, channel, text, selection)
        assert(not view.shown and r == live and channel == "trans")
        if selection then assert(selection == highlight.selected_text and text == selection.text) end
        if session then session.view, session.channel = view, channel end
        attaches = attaches + 1
    end,
    detach = function(view)
        assert(view.shown)
        detaches = detaches + 1
    end,
}
-- Off keeps the ordinary close path. The pin may also start in Translate only.
highlight.selected_text = tide
translator:showTranslation("tide", true, nil, nil, true)
ui:close(ui.views[1])
assert(not highlight.selected_text and attaches == 0 and detaches == 0)
config.showPin, config.channels = true, "trans"
highlight.selected_text = tide
translator:showTranslation("tide", true, nil, nil, true)
local entry = ui.views[2]
assert(attaches == 1 and entry.context.selection == tide)
session = { reader = live, channel = "trans", view = entry }
assert(not request(live, "tide", phrase))
assert(not request(live, "obsolete", tide))
config.channels = "dict"
assert(not request(live, "tide", tide))
config.channels = "both"
-- No work from a stale deferred callback, including on an identical query.
offline = true
assert(request(live, "tide", tide))
assert(highlight.selected_text == tide)
local old = deferred
assert(request(live, "tide", tide))
old()
assert(requests == 2)
session.pending = {}
deferred()
assert(requests == 2)
session.pending = nil
assert(request(live, "tide", tide))
config.channels = "dict"
deferred()
assert(requests == 2)
config.channels, offline = "both", false

local function stale(owner, key, value, completed, malformed)
    local previous = owner[key]
    during = function(result)
        owner[key] = value
        return completed, malformed or result
    end
    assert(request(live, "tide", tide))
    assert(owner[key] == value and #ui.views == 2 and #ui.messages == 0)
    owner[key], during = previous, nil
end
stale(highlight, "selected_text", span("tide", 8), true)
tide.pos0 = { page = 2, x = 70, y = 31 }
stale(tide.pos0, "y", 56, true)
tide.pos0 = 1
stale(live, "document", {}, false)
stale(reader, "instance", {}, true, {})
stale(session, "channel", "dict", false)
stale(config, "showPin", false, true)
-- A live cancellation and a malformed response keep the source for retry.
during = function() return false end
session.pending = { channel = "trans" }
assert(request(live, "tide", tide) and not session.pending)
assert(ui.messages[1].text == "Translation interrupted." and highlight.selected_text == tide)
during = function() return true, {} end
session.pending = { channel = "trans" }
assert(request(live, "tide", tide) and not session.pending)
assert(ui.messages[2].text == "Translation failed." and highlight.selected_text == tide)
during = nil
assert(request(live, "tide", tide))
local view = session.view
assert(view.context.original == "tide" and view.context.translation == "marea")
assert(view.context.source_lang == "en" and view.context.target_lang == "es")
-- The controller may adopt the new view before closing the original window.
ui:close(entry)
assert(highlight.selected_text == tide, "old window cleared the new translation source")
local superseded = view.rows[1][1].callback
local copy = view:makeDockRows()[1][1].callback
superseded()
assert(not clipboard)
local nested = { vocabulary_lookup_context = { parent = view } }
loaded.kindle_dialog_ownership.show(live, nested)
live.dictionary.dict_window = nested
copy()
assert(clipboard == "marea")
clipboard = nil
view.selected_translation = "marea"
local icons, labels = view:selectionActions()
assert(labels[1].id == "save_definition")
labels[1].callback()
assert(saved.current())
-- PageUpdate clears the source. Reading survives Pin and Unpin, writing does not.
highlight:clear()
copy()
assert(clipboard == "marea" and not saved.current())
saved, clipboard = nil, nil
labels[1].callback()
assert(not saved)
icons, labels = view:selectionActions()
assert(icons[2].id == "copy_selection" and labels[1].id == "cancel_selection")
view.selected_translation = nil
copy = view:makeDockRows()[1][1].callback
local pinned = session
session, view.context.pinned = nil, nil
copy()
assert(clipboard == "marea")
session, view.context.pinned, clipboard = pinned, true, nil
highlight.selected_text = phrase
live.document = {}
copy()
assert(not clipboard)
live.document = view.context.document
assert(request(live, phrase.text, phrase))
copy()
assert(not clipboard and session.view.context.selection == phrase)
local latest = session.view
latest.selected_translation = "faro"
icons, labels = latest:selectionActions()
assert(icons[2].id == "book_note" and labels[1].id == "cancel_selection")
live.dictionary.dict_window = nil -- A second nested dictionary was just closed.
ui:close(view)
assert(not nested.shown)
ui:close(latest)
assert(highlight.selected_text == phrase and detaches == 3)

session.pending = { channel = "trans", text = "typed" }
assert(request(live, "typed", nil))
local manual = session.view.context
assert(manual.original == "typed" and not manual.word and not manual.selection)
ui:close(session.view)
print("Pinned translation handoff, retry, stale responses and callbacks passed")
