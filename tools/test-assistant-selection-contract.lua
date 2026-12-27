-- Drive the installed callbacks, including the point where KOReader discards a selection.
local tools = arg[0]:match("^(.*[/])") or "./"
local fixture = dofile(tools .. "test-assistant-fixture.lua")
local function noop() end
local function identity(v) return v end
local widget = { extend = function(_, spec) return spec end }
local settings = {
    auto_check_updates = false, dictionary_context_mode = "none", dictionary_context_chars = 75,
    dictionary_bypass_enabled = true, dictionary_enable_streaming = false,
    highlight_bypass_enabled = true, highlight_bypass_action = "explain",
}
local base = {
    provider = "provider", features = {
        is_general_context = true, is_book_context = true, is_multi_book_context = true,
        book_metadata = {}, books_info = {}, dictionary_context_mode = "none",
        enable_streaming = true, selection_data = { text = "previous" },
    },
}
local actions = {
    quick_define = { id = "quick_define", enabled = true },
    explain = { id = "explain", enabled = true },
    dictionary = { id = "dictionary", enabled = true, compact_view = true },
    translate = { id = "translate", enabled = true },
}
local service = {
    initialize = noop,
    getAction = function(_, group, id) assert(group == "highlight") return actions[id] end,
    getHighlightMenuActionObjects = function() return { actions.quick_define } end,
    getDictionaryPopupActionObjects = function() return { actions.dictionary } end,
}
local callbacks, dict, highlight = {}, {}, {}
local ui = { document = { file = "book" }, dictionary = dict, highlight = highlight }
local entry = { word = "word", book_title = "source" }
local pending, dispatched, captured, selected
local function selectWord()
    assert(not pending)
    dispatched, captured = nil, nil
    selected = { text = "word", pos0 = {}, pos1 = {}, sboxes = {}, pboxes = {}, ext = {}, page = 7 }
    highlight.selected_text = selected
    local expected = {}
    for key, value in pairs(selected) do expected[key] = value end
    return expected
end
local function release(self)
    assert(self.selected_text == selected)
    for key in pairs(selected) do selected[key] = nil end
    self.selected_text = nil
end
highlight.clear, highlight.onClose = release, release
highlight.onShowHighlightMenu, highlight.getSelectedWordContext = noop, noop
function highlight:addToHighlightDialog(id, factory) callbacks[id] = factory end
function dict:onLookupWord() return "native" end
function dict:cleanSelection(word) return word end
function dict:captureVocabularyLookup(word, owner)
    assert(owner == highlight and owner.selected_text.text == word and captured)
    return { entry = entry }
end
local dialogs = {}
function dialogs.extractSurroundingContext(reader, word, mode, chars)
    assert(reader == ui and word == "word" and highlight.selected_text.text == word)
    assert(chars == settings.dictionary_context_chars and not captured)
    captured = mode
    return "around"
end
function dialogs.showChatGPTDialog(reader, text, config)
    assert(reader == ui and text == "word" and not highlight.selected_text)
    dispatched = { config = config }
end
function dialogs.executeDirectAction(reader, action, text, config, plugin, _, source, popup)
    assert(reader == ui and text == "word" and plugin.ui == ui)
    assert(not highlight.selected_text or popup)
    dispatched = { action = action, config = config, entry = source, popup = popup }
end
local modules = {
    ["ui/widget/container/widgetcontainer"] = widget, ["ui/widget/focusmanager"] = widget,
    ["ui/uimanager"] = { scheduleIn = noop }, ["apps/reader/readerui"] = { instance = ui },
    ["ui/network/manager"] = { runWhenOnline = function(_, fn) assert(not pending) pending = fn end },
    ["koassistant_ui.quick_settings"] = noop,
    ["prompts.system_prompts"] = { getEffectiveDictionaryLanguage = function() return "French" end },
    device = { hasClipboard = function() return true end }, logger = { info = noop, warn = noop },
    koassistant_languages = { getAllIds = noop }, koassistant_gettext = identity,
    koassistant_dialogs = dialogs, koassistant_constants = {}, koassistant_settings_schema = {},
    ["koassistant_ui.prompts_manager"] = {}, ["koassistant_ui.settings_manager"] = {},
    doi_resolver = {},
    action_service = { new = function() return service end, getActionDisplayText = function(a) return a.id end },
}
local env = fixture(modules, base)
local plugin = setmetatable({ ui = ui }, { __index = env.loadMain() })
assert(env.configuration_loaded, "Plugin did not read its own configuration")
plugin.settings = { readSetting = function(_, key) assert(key == "features") return settings end }
for _, method in ipairs({
    "initSettings", "onDispatcherRegisterActions", "patchDocSettingsForChatIndex", "registerToMainMenu",
    "patchFileManagerForMultiSelect", "ensureInitialized", "updateConfigFromSettings", "_checkRequirements",
}) do plugin[method] = noop end
plugin:init()
plugin:syncHighlightBypass()

local function resume()
    assert(pending and not dispatched)
    local run = pending
    pending = nil
    run()
end
local function checkSelection(expected, action)
    assert(dispatched.action == action)
    local config = dispatched.config
    assert(config ~= base and config.provider == base.provider and config.features ~= base.features)
    local features = config.features
    local data = assert(features.selection_data)
    assert(data.text == "word" and data.pos0 == expected.pos0 and data.pos1 == expected.pos1)
    assert(data.sboxes == expected.sboxes and data.pboxes == expected.pboxes and data.ext == expected.ext)
    if config.context == "highlight" then
        assert(data.page == 7 and data.drawer == nil and data.color == nil)
    else
        assert(data.drawer == (expected.drawer or "lighten") and data.color == (expected.color or "yellow"))
        assert(not features.is_general_context and not features.is_book_context and not features.is_multi_book_context)
    end
    return features
end

local expected = selectWord()
callbacks.koassistant_dialog(highlight).callback()
local compose = checkSelection(expected)
assert(captured == "sentence" and compose._focused_composer and not compose.book_metadata and not compose.books_info)
assert(compose._compose_nearby_text == "around" and compose._compose_include_nearby == false)

local quick = callbacks["90_01_koassistant_quick_define"]
expected = selectWord()
selected.drawer, expected.drawer, selected.color, expected.color = "underscore", "underscore", "red", "red"
quick(highlight).callback()
assert(not highlight.selected_text and captured == "sentence")
resume()
local result = checkSelection(expected, actions.quick_define)
assert(result.dictionary_context == "" and result._original_context == "around")
assert(result._original_context_mode == "sentence" and result.book_metadata == base.features.book_metadata)

selectWord()
quick(highlight).callback()
ui.document = { file = "another" }
resume()
assert(not dispatched, "A new document received an old Quick request")

settings.dictionary_context_mode = "paragraph"
actions.quick_define.local_handler = true
expected = selectWord()
quick(highlight).callback()
assert(checkSelection(expected, actions.quick_define).dictionary_context == "around" and captured == "paragraph")
actions.quick_define.local_handler = nil

expected = selectWord()
assert(highlight:onShowHighlightMenu())
result = checkSelection(expected, actions.explain)
assert(dispatched.config.context == "highlight" and result._original_context_mode == "paragraph")
assert(result._original_context == "around" and result.dictionary_context == "")
settings.highlight_bypass_action = "translate"
expected = selectWord()
assert(highlight:onShowHighlightMenu())
assert(not checkSelection(expected, actions.translate)._original_context and not captured)

expected = selectWord()
local closed = false
dict:onLookupWord("word", false, nil, highlight, nil, function()
    assert(not highlight.selected_text and not pending)
    closed = true
end)
assert(closed and captured == "paragraph")
resume()
result = checkSelection(expected, actions.dictionary)
assert(dispatched.entry == entry and result.dictionary_context == "around" and result.dictionary_language == "French")
assert(result.storage_key == "__SKIP__" and result.enable_streaming == false and result.minimal_buttons)
assert(dict:onLookupWord("word", true, nil, highlight) == "native")

local function dictionaryButton()
    local popup = { word = "word", highlight = highlight, vocabulary_lookup_context = { entry = entry } }
    local buttons = { {} }
    plugin:onDictButtonsReady(popup, buttons)
    return buttons[2][1].callback, popup
end
expected = selectWord()
local callback, popup = dictionaryButton()
callback()
highlight:clear()
resume()
assert(checkSelection(expected, actions.dictionary)._original_context_mode == "paragraph")
assert(dispatched.popup == popup and dispatched.entry == entry)

selectWord()
callback, popup = dictionaryButton()
highlight.selected_text = { text = "unrelated" }
callback()
resume()
result = dispatched.config.features
assert(dispatched.popup == popup and dispatched.entry == entry and not captured)
assert(not result.selection_data and result._no_context_available and result.dictionary_context == "")
assert(base.features.selection_data.text == "previous" and base.features.enable_streaming)
assert(base.features.is_book_context and not base.features._original_context and not base.context)
print("KOAssistant compose, quick, highlight and dictionary selection contracts passed")
