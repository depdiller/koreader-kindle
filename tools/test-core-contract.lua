-- Run from the repository root with luajit tools/test-core-contract.lua.
-- Exercise pure rules without loading KOReader, storage adapters or widget builders.
-- An empty proxy traps even assignments to names that are already allowed.
local function readonly(name, allowed)
    return setmetatable({}, {
        __index = function(_, key)
            if allowed[key] ~= nil then return allowed[key] end
            error("Forbidden read of " .. name .. "." .. tostring(key), 2)
        end,
        __newindex = function(_, key)
            error("Forbidden write to " .. name .. "." .. tostring(key), 2)
        end,
        __metatable = false,
    })
end

local function environment(name)
    return readonly(name, {
        assert = assert, type = type, setmetatable = setmetatable,
        ipairs = ipairs, pairs = pairs, unpack = unpack,
        math = readonly("math", {
            abs = math.abs, ceil = math.ceil, floor = math.floor, max = math.max, min = math.min,
        }),
        table = readonly("table", { sort = table.sort }),
    })
end

local entry = { word = "river", definition_kind = "dictionary", definition_word = "bank" }
local page = { pos0 = { page = 2 }, pos1 = { page = 2 }, pboxes = { { x = 1, y = 2, w = 3, h = 4 } } }

-- Keep one public example per module. Detailed cases belong in the feature tests.
local cases = {
    ["lookup/selection"] = function(selection)
        local icons, labels = selection.plan{lookup_selection=true, word="", save_definition=true}
        assert(icons[1] == "lookup_selection" and #labels == 0)
    end,
    ["vocabulary/presentation"] = function(presentation)
        local unit, value = presentation.interval(60)
        assert(unit == "minutes" and value == 1)
    end,
    ["vocabulary/words"] = function(words)
        assert(words.step(1, 3, -1) == 3)
    end,
    ["assistant/definition"] = function(definition)
        assert(definition.word(entry, entry.definition_word) == entry.word)
    end,
    ["lookup/source"] = function(source)
        local word, original, article = source.dictionaryDefinition({ entry = entry }, entry.definition_word)
        assert(word == entry.word and original == entry and article == entry.definition_word)
    end,
    ["pdf/note-placements"] = function(placements)
        local batch = placements(page)
        assert(#batch == 1 and batch[1].page == 2 and batch[1].pboxes == page.pboxes)
    end,
    ["platform/library"] = function(library)
        local change = library.choose("simpleui", "standard")
        assert(library.selected(true, change.disable_simpleui, true) == "standard")
    end,
    ["selection/actions"] = function(actions)
        local buttons = { ["04_note"] = {}, ["06_search"] = {} }
        local primary = actions.group(actions.candidates(buttons, false), function(id) return buttons[id] end, {})
        assert(primary[1].role == "search_selection" and primary[2].role == "book_note")
    end,
    ["selection/lifecycle"] = function(lifecycle)
        assert(lifecycle.clear(true, 2, 1) == "ignore" and lifecycle.clear(true, 2, 2) == "consume")
    end,
    ["ui/action-anchors"] = function(anchors)
        assert(anchors.overlapArea(0, 0, { w = 3, h = 5 }, page.pboxes) == 6)
    end,
    ["ui/action-rows"] = function(rows)
        local widths, height = rows.fit({ { width = 2, height = 3 }, { width = 2, height = 4 } }, 8, 1)
        assert(widths[1] == 3 and widths[2] == 4 and height == 4)
    end,
    ["ui/page-preview"] = function(preview)
        assert(preview.neighbor(1, 2, 2) == 2 and not preview.neighbor(1, 0, 2))
    end,
    ["vocabulary/card"] = function(card)
        local kind, word = card.definitionOrigin(entry)
        assert(kind == "dictionary" and word == entry.definition_word)
    end,
    ["vocabulary/review"] = function(review)
        local session = review.new()
        session.item = entry
        assert(session:reveal(entry) and not session:reveal(entry))
        session:advance()
        assert(not session.revealed and not session.item)
    end,
}

local count = 0
for name, check in pairs(cases) do
    local env = environment(name)
    local chunk = assert(loadfile("addons/modules/kindlehf/" .. name .. ".lua"))
    local core = setfenv(chunk, env)()
    local ok, problem = pcall(setfenv(check, env), core)
    assert(ok, name .. ": " .. tostring(problem))
    count = count + 1
end
print("Isolated core contracts verified: " .. count)
