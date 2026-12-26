local Definition = dofile("addons/modules/kindlehf/assistant/definition.lua")

local entry = { word = "reading term" }
assert(Definition.word(entry, "term") == "reading term")
assert(Definition.word(entry, nil) == "reading term")
assert(Definition.word(nil, "two words") == "two words")
assert(Definition.word({}, "query") == "query")
assert(Definition.word({ word = "  " }, "query") == nil)
assert(Definition.word(nil, "\t\n") == nil)
assert(Definition.word(nil, nil) == nil)

assert(Definition.kind(nil, nil, nil) == "koassistant")
assert(Definition.kind(false, false, {}) == "koassistant")
assert(Definition.kind(false, true, nil) == "ai")
for _, flag in ipairs({ "compact_view", "dictionary_view", "minimal_buttons" }) do
    local action = { [flag] = true }
    assert(Definition.kind(nil, nil, action) == "ai", flag)
    assert(Definition.kind(true, false, action) == "ai_translation", flag)
    action.translate_view = true
    assert(Definition.kind(false, true, action) == "ai_translation", flag)
end
assert(Definition.kind(nil, nil, { translate_view = true }) == "ai_translation")
assert(Definition.kind(true, true, nil) == "ai_translation")
local start = dofile("addons/plugins/koassistant.koplugin/koassistant_request_owner.lua")()
local reader = { document = {} }
local first = start(reader, reader)
assert(first(reader))
local second = start(reader, reader)
assert(not first(reader) and second(reader))
assert(not second(reader, {}) and not second({}))
reader.document = {}
assert(not second(reader))
local from_manager = start({}, nil)
assert(from_manager(nil))
-- Retain a real popup command across two selections on the same viewer.
local Viewer, writes = {}, {}
local function noop() end
local function spec(_, opts) return opts end
local function install(_, init) init() end
local function getDataDir() return "addons" end
local windows = {
    show = function(owner, popup, slot) owner[slot], popup.owner = popup, owner end,
    close = function(popup) popup.owner._text_selection_popup = nil end,
    isActive = function(popup) return popup.owner._text_selection_popup == popup end,
}
local modules = {
    logger = { info = noop }, gettext = function(s) return s end,
    userpatch = { registerPatchPluginFunc = install }, koassistant_chatgptviewer = Viewer,
    device = { screen = { getWidth = function() return 600 end, scaleBySize = spec }, hasClipboard = noop },
    datastorage = { getDataDir = getDataDir }, kindle_dialog_ownership = windows,
    ["ui/widget/buttondialog"] = { new = spec },
    kindle_action_layout = {
        selectionMenu = function(actions, width) return actions, width end,
        textSelection = function() return {} end, installWrappedLabels = noop,
    },
    vocab_selection = function(_, text, _, _, options)
        assert(options.current())
        writes[#writes + 1] = text
    end,
}
local env = setmetatable({
    package = { loaded = modules }, require = function(name) return modules[name] or {} end,
    dofile = function() return Definition end,
}, { __index = _G })
setfenv(assert(loadfile("addons/patches/23-koa-popup.lua")), env)()
local options = { owner = {}, original_highlighted_text = "book" }
local old = Viewer.buildTextSelectionPopup("one", options)
local active = Viewer.buildTextSelectionPopup("two", options)
old.buttons[1].callback()
active.buttons[1].callback()
windows.close(active)
active.buttons[1].callback()
assert(#writes == 1 and writes[1] == "two")
print("KOAssistant definition, stale selection and late response contracts passed")
