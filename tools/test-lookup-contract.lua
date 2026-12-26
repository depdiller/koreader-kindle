local Selection = dofile("addons/modules/kindlehf/lookup/selection.lua")
local Source = dofile("addons/modules/kindlehf/lookup/source.lua")

-- Command order and availability are independent of widget geometry.
for _, case in ipairs({
    {
        name = "dictionary fragment",
        available = { lookup_selection = true, book_note = true, copy_selection = true,
            word = "run", save_definition = true },
        icons = "lookup_selection book_note copy_selection", labels = "save_definition",
    },
    {
        name = "translation without clipboard or note source",
        available = { lookup_selection = true, word = "run", save_definition = true, cancel_selection = true },
        icons = "lookup_selection", labels = "save_definition cancel_selection",
    },
    {
        name = "phrase without dictionary",
        available = { book_note = true, copy_selection = true, save_definition = true, cancel_selection = true },
        icons = "book_note copy_selection", labels = "cancel_selection",
    },
    {
        name = "empty query",
        available = { lookup_selection = true, word = "", save_definition = true },
        icons = "lookup_selection", labels = "",
    },
    {
        name = "vocabulary unavailable",
        available = { word = "run", cancel_selection = true },
        icons = "", labels = "cancel_selection",
    },
}) do
    local icons, labels = Selection.plan(case.available)
    assert(table.concat(icons, " ") == case.icons, case.name)
    assert(table.concat(labels, " ") == case.labels, case.name)
end

-- A delayed command must not affect a newer selection, even with identical text.
local token, calls = {}, 0
local first = token
local function run() calls = calls + 1 end
local icons, labels = Selection.buttons({
    current = function() return token == first end,
    word = "word", lookup_selection = run, save_definition = run, cancel_selection = run,
}, { selectionIcon = function(spec) return spec end }, function(text) return text end)
icons[1].callback()
labels[1].callback()
token = {}
icons[1].callback()
labels[1].callback()
labels[2].callback()
assert(calls == 2)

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

-- Translation accepts a single lexical token.
assert(Source.translationWord("running") == "running")
assert(Source.translationWord("бежать") == "бежать")
for _, text in ipairs({ "", "run fast", "run\nfast", "123!?" }) do
    assert(not Source.translationWord(text))
end

-- Existing notes prefer the annotation. Definitions prefer the selected range.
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
local index, target = Source.noteTarget(request, reader)
assert(index == 1 and not target)
assert(Source.vocabularySelection(request, reader) == selection)

-- A matching range or recycled annotation index does not establish ownership.
reader.highlight.selected_text = { pos0 = "start", pos1 = "end" }
assert(not Source.activeHighlight(request, reader))
assert(Source.vocabularySelection(request, reader) == annotation)
reader.annotation.annotations[1] = { text = "running" }
assert(not Source.vocabularySelection(request, reader))

-- After a Wi-Fi prompt, the snapshot may be saved but the new highlight must survive.
request.detached_selection = true
index, target = Source.noteTarget(request, reader)
assert(not index and not target, "stale annotation must not create another note")
request.annotation_index = nil
index, target = Source.noteTarget(request, reader)
assert(not index and target == selection)
assert(Source.vocabularySelection(request, reader) == selection)
assert(not Source.activeHighlight(request, reader))
selection.pos1 = nil
assert(not Source.vocabularySelection(request, reader))
selection.pos1 = "end"
assert(not Source.liveReader(request, { document = reader.document }))
reader.document = {}
assert(not Source.vocabularySelection(request, Source.liveReader(request, reader)))
print("Lookup selection and source contracts passed")
