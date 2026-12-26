local Source = dofile("addons/modules/kindlehf/lookup/source.lua")

-- The lookup query, dictionary headword and original selection can all differ.
local entry = { word = "running", source = "book range" }
local context = { entry = entry, parent = {} }
local word, captured, headword = Source.dictionaryDefinition(context, "courir", "run", { word = "sprint" })
assert(word == "running" and captured == entry and headword == "sprint")
assert(entry.word == "running" and entry.source == "book range" and not entry.definition_word)
word, captured, headword = Source.dictionaryDefinition(nil, "running", "run", nil)
assert(word == "running" and captured == nil and headword == "run")
word, captured, headword = Source.dictionaryDefinition({}, "running", nil, {})
assert(word == "running" and captured == nil and headword == "running")

assert(Source.translationWord("running") == "running")
assert(Source.translationWord("бежать") == "бежать")
for _, text in ipairs({ "", "run fast", "run\nfast", "123!?" }) do
    assert(not Source.translationWord(text))
end

local selection = { pos0 = "start", pos1 = "end" }
local annotation = { text = "running" }
local reader = {
    document = {},
    highlight = { selected_text = selection },
    annotation = { annotations = { annotation } },
}
local request = {
    reader = reader, document = reader.document, selection = selection,
    annotation_index = 1, annotation = annotation,
}
assert(Source.liveReader(request, reader) == reader)
assert(Source.activeHighlight(request, reader) == reader.highlight)
assert(Source.vocabularySelection(request, reader) == selection)

-- A matching range or recycled annotation index does not establish ownership.
reader.highlight.selected_text = { pos0 = "start", pos1 = "end" }
assert(not Source.activeHighlight(request, reader))
assert(Source.vocabularySelection(request, reader) == annotation)
reader.annotation.annotations[1] = { text = "running" }
assert(not Source.vocabularySelection(request, reader))

-- After a Wi-Fi prompt, the snapshot may be saved but the new highlight must survive.
request.detached_selection = true
assert(Source.vocabularySelection(request, reader) == selection)
assert(not Source.activeHighlight(request, reader))
selection.pos1 = nil
assert(not Source.vocabularySelection(request, reader))
selection.pos1 = "end"
assert(not Source.liveReader(request, { document = reader.document }))
reader.document = {}
assert(not Source.vocabularySelection(request, Source.liveReader(request, reader)))
print("Lookup source contract passed")
