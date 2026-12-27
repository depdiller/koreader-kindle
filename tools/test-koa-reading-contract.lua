-- Run from the repository root with luajit, without a KOReader installation.
package.path = "addons/plugins/koassistant.koplugin/?.lua;" .. package.path

local Arabic = require("koassistant.reading.parser.arabic")
local Decode = require("koassistant.reading.parser.decode")
local Merge = require("koassistant.reading.parser.merge")
local Occurrences = require("koassistant.reading.parser.occurrences")
local Selection = require("koassistant.reading.picker.selection")
local Sharing = require("koassistant.reading.context.sharing")
local Text = require("koassistant.reading.context.text")
local Bounds = require("koassistant.reading.chapters.boundaries")
local hierarchy = require("koassistant.reading.chapters.hierarchy")
local Coverage = require("koassistant.reading.chapters.coverage")
local Counts = require("koassistant.reading.chapters.distribution")
local Terms = require("koassistant.reading.chapters.terms")
local Tree = require("koassistant.reading.chapters.tree")

local function parseAndMerge()
    local function decode(input)
        if input == '{"Key-Figures":[]}' then return { ["Key-Figures"] = {} } end
        error("unexpected input")
    end
    for _, input in ipairs{
        '{"Key-Figures":[]}',
        '```json\n{"Key-Figures":[]}\n```',
        'Here is the result: {"Key-Figures":[]} (done)',
    } do
        assert(Decode.isJSON(input))
        local parsed = assert(Decode.parse(input, decode))
        assert(parsed.type == "nonfiction" and parsed.key_figures and not parsed["Key-Figures"])
    end
    local bad, err = Decode.parse("unrecognized", decode)
    assert(not bad and err == "failed to parse JSON from response")
    local original = { characters = {{ name = "Anne" }}, timeline = {{ event = "Begin" }} }
    local change = {
        characters = {{ name = "ANNE", role = "Lead" }, { name = "Jane" }},
        timeline = {{ event = "Begin" }},
        current_state = { summary = "Later" },
    }
    local merged = Merge.merge(original, change)
    assert(merged == original and #merged.characters == 2 and merged.characters[1].role == "Lead")
    assert(#merged.timeline == 2 and merged.current_state == change.current_state)
end

local function search()
    local item = { name = "Anne Smith (Annie)", aliases = { "Anne", "A.B.", "ANNE SMITH", "An" } }
    local text = "“Anne Smith” met Annie. Anne, not Joanne or Anne2."
    assert(Occurrences.countItemOccurrences(item, text:lower()) == 3)
    local matches = Occurrences.findItemsInChapter({
        { key = "characters", label = "Cast", items = { item } },
        { key = "timeline", label = "Arc", items = {{ event = "Anne" }} },
    }, text)
    assert(#matches == 1 and matches[1].category_label == "Cast" and matches[1].count == 3)
    local notes = Occurrences.highlights(item, {{ text = "A.B. or Anne" }, { text = "No match" }})
    assert(#notes == 1 and notes[1] == "A.B. or Anne")
    assert(Arabic.normalizeArabic("ٱلْفَلَقِ") == Arabic.normalizeArabic("الفلق"))
    assert(Occurrences.countItemOccurrences({ name = "النادي" }, "ناديه") == 1)
    local name, aliases = Terms.names(item)
    assert(name == "Anne Smith" and #aliases == 2)
    assert(Terms.count(text:lower(), "Anne") == 4) -- PDF labels count literal substrings.
    assert(Terms.pattern(name, aliases, Arabic.buildArabicSearchRegex) == "Anne Smith|Anne|A\\.B\\.")
end

local function context()
    local features = { provider = "local", trusted_providers = { "remote", "local" } }
    assert(Sharing.trusted(features))
    local denied = Sharing.permissions({}, false)
    local highlights = Sharing.permissions({ enable_highlights_sharing = true }, false)
    local full = Sharing.permissions({}, true)
    local action = { use_highlights = true, use_annotations = true }
    local legacy = { used_annotations = true }
    assert(not Sharing.includeXray(legacy, action, denied, true))
    assert(not Sharing.includeXray(legacy, action, highlights, false))
    assert(Sharing.includeXray(legacy, action, highlights, true))
    local cache = { used_annotations = true, used_highlights = false, used_book_text = false }
    assert(not Sharing.includeXray(cache, action, highlights, true))
    assert(not Sharing.includeXray(cache, {}, full, true))
    assert(Sharing.includeXray(cache, action, full, false))
    local degraded = { _annotations_degraded = true, annotations = "excerpt", highlights = "excerpt" }
    local warnings = Sharing.unavailable(degraded, action, highlights, false)
    assert(#warnings == 1 and warnings[1] == "annotations (using highlights only)")

    local blocks = {{ text = "Full", { word = "First" }, {} }, {{ word = "second" }}}
    assert(Text.page(blocks) == "First second")
    local parts = {}
    assert(Text.appendChapterPage(parts, blocks) == 10 and table.concat(parts, " ") == "Full second")
    local hyphenated = "An" .. string.char(0xC2, 0xAD) .. "ne" .. string.char(0xC2, 0xA0) .. "Smith"
    assert(Terms.normalize(hyphenated) == "anne smith")
    local result = Text.finish({}, "abcdefgh", 4, 0.25, 0.75, "%d-%d")
    assert(result.truncated and result.coverage_start == 50 and result.coverage_end == 75)
    assert(result.text == "50-75\n\nefgh" and result.char_count == #result.text)
end

local function chapters()
    local toc = {
        { page = 1, depth = 1, title = "Book" },
        { page = 2, depth = 2, title = "Marker" },
        { page = 2, depth = 2, title = "Intro" },
        { page = 5, depth = 2, title = "Body" },
        { page = 9, depth = 1, title = "End" },
    }
    local scope = { start_page = 5, end_page = 8 }
    local page, complete = Coverage.fromMetadata({ scope = scope, progress_decimal = 0.3 }, 12)
    assert(page == 8 and complete)
    assert(Coverage.fromMetadata({ progress_decimal = 0.45 }, 12) == 5)
    local ranges = Coverage.ranges(29, 45, 10)
    assert(#ranges == 3 and ranges[2].is_current and ranges[3].unread and ranges[3].end_page == 45)
    assert(Coverage.range(51, 1000).start_page == 51)
    local list = Bounds.all(toc, 6, 12, nil, 4)
    assert(#list == 3 and list[1].title == "Intro" and list[1].end_page == 4)
    assert(list[2].is_current and list[2].parent_title == "Book" and list[3].unread)
    local scoped = Bounds.all(toc, 6, 12, nil, 4, scope)
    assert(scoped[1].out_of_scope and not scoped[2].out_of_scope and scoped[3].out_of_scope)
    local hierarchy_items = hierarchy(toc, 6, 12, 4, scope)
    assert(not hierarchy_items[1].out_of_scope and hierarchy_items[1].end_page == 8)

    local data = Counts.new(scoped, true)
    Counts.record(data, 2, 0)
    assert(Counts.pending(data) and data.chapter_counts[2] == 0 and not data.chapter_counts[3])
    Counts.record(data, 1, 3)
    Counts.record(data, 3, 5)
    assert(not Counts.pending(data) and data.total_mentions == 8 and data.max_count == 5)
    assert(Counts.initialFocus(scoped, { 3, 4, 6 }) == 4)
    assert(Counts.bar(3, 5, 5) == "███░░  3")
end

local function navigation()
    local nodes = {
        { depth = 1, start_page = 1, text = "First" },
        { depth = 2, start_page = 1, text = "Child", is_current = true },
        { depth = 1, start_page = 5, text = "Next" },
    }
    local rows = Tree.initial(nodes, true)
    assert(#rows == 2 and rows[1]._is_parent)
    local refreshes = 0
    local function change(node, expanded) node.expanded = expanded end
    local function refresh() refreshes = refreshes + 1 end
    local expand, collapse = Tree.bind(nodes, rows, true, nil, change, refresh)
    assert(#rows == 3 and rows.current == 2 and nodes[1].expanded and refreshes == 0)
    collapse(1)
    assert(#rows == 2 and rows[2] == nodes[3] and not nodes[1].expanded)
    expand(1)
    expand(1)
    assert(#rows == 3 and rows[2] == nodes[2] and refreshes == 2)
end

local function books()
    local entries = {
        { title = "A.B", status = "reading", progress = 0.75 },
        { title = "AAB", status = "abandoned", progress = 0.74 },
        { author = "A.B", status = "complete" },
    }
    local filters = {{ id = "finished_75" }, { id = "reading" }, { id = "on_hold" }}
    local counts = Selection.counts(entries, "a.b", filters)
    assert(counts.finished_75 == 2 and counts.reading == 1 and counts.on_hold == 0)
    assert(Selection.filter(entries, "on_hold")[1] == entries[2])
    local selected = {}
    Selection.toggle(selected, "A")
    Selection.toggle(selected, "B")
    Selection.toggle(selected, "A")
    assert(Selection.count(selected) == 1 and selected.B)
end

parseAndMerge()
search()
context()
chapters()
navigation()
books()
print("KOAssistant reading contracts passed")
