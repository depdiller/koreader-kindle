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
print("KOAssistant definition and late response contracts passed")
