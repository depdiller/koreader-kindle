local Card = dofile("addons/modules/kindlehf/vocabulary/card.lua")

local source = { "/book", "hash", 1, "word", "", "" }
for _, pos in ipairs({ 1, 21, "/xpointer" }) do
    source[3] = pos
    assert(Card.validateSource(source) == source)
end
for _, pos in ipairs({ false, 0, -1, 1.1, "", " ", "\194\160" }) do
    source[3] = pos
    assert(not Card.validateSource(source))
end
local expected = { word = "went", note = "travel", definition_kind = "dictionary", definition_word = "go" }
local kind, headword = Card.definitionOrigin(expected)
assert(kind == "dictionary" and headword == "go")
assert(not Card.definitionOrigin({ definition_kind = "unknown" }))
local current = {}
for k, v in pairs(expected) do current[k] = v end
current.review_time = 99
assert(Card.sameContent(current, expected) and Card.initial_review_delay == 300)
for _, field in ipairs({ "note", "source", "definition_kind", "definition_word", "book_title",
        "prev_context", "next_context", "highlight", "word" }) do
    current[field] = "changed"
    assert(not Card.sameContent(current, expected), field)
    current[field] = expected[field]
end
print("Vocabulary source boundaries and replacement snapshots verified")
