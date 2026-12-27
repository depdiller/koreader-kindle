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
    local list = { sort = table.sort }
    local allowed = {
        assert = assert, type = type, setmetatable = setmetatable,
        ipairs = ipairs, pairs = pairs, unpack = unpack,
        math = readonly("math", {
            abs = math.abs, ceil = math.ceil, floor = math.floor, max = math.max, min = math.min,
        }),
        table = readonly("table", list),
    }
    if name == "platform/locale" then allowed.next = next end
    if name == "notes/editor" or name == "selection/annotations" then
        allowed.pcall, allowed.error = pcall, error
    end
    if name == "koassistant_action_slots" then allowed.tonumber, allowed.error = tonumber, error end
    if name == "koassistant_stream_response" then allowed.tostring = tostring end
    if name == "lookup/translation-format" or name == "vocabulary/storage/reconciliation" then
        list.concat = table.concat
    end
    return readonly(name, allowed)
end

-- Inspect nested functions too. An import inside a rarely triggered error path
-- must fail even if the example only exercises the success path.
local jitutil = require("jit.util")
local opcodes = require("jit.vmdef").bcnames
local function checkGlobals(chunk, env)
    local info = jitutil.funcinfo(chunk)
    for pc = 1, info.bytecodes - 1 do
        local instruction = jitutil.funcbc(chunk, pc)
        local offset = (instruction % 256) * 6
        local op = opcodes:sub(offset + 1, offset + 4)
        if op == "GGET" or op == "GSET" then
            local key = jitutil.funck(chunk, -1 - bit.rshift(instruction, 16))
            assert(op ~= "GSET", info.source .. " writes global " .. key)
            assert(env[key])
        end
    end
    for i = 1, info.gcconsts do
        local child = jitutil.funck(chunk, -i)
        if type(child) == "proto" then checkGlobals(child, env) end
    end
end

local function loadCore(name)
    local dir = name:match("^koassistant_") and "addons/plugins/koassistant.koplugin/" or "addons/modules/kindlehf/"
    local chunk = assert(loadfile(dir .. name .. ".lua"))
    local env = environment(name)
    checkGlobals(chunk, env)
    return setfenv(chunk, env)(), env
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
    ["lookup/dictionary-toolbar"] = function(toolbar)
        local fit = toolbar.fit(201, 40, 2, true, 56, 59, false)
        assert(fit.vocab_width == 56 and fit.assistant_width == 59)
        assert(toolbar.fit(200, 40, 2, true, 56, 59, false).separate_vocab)
    end,
    ["lookup/translation-format"] = function(format)
        local style = { PTF_HEADER = "@", PTF_BOLD_START = "<b>", PTF_BOLD_END = "</b>" }
        local text, details, display = format.parse({ { { "river" }, { "bank" } } }, nil, style)
        assert(display == "@<b>river bank</b>" and format.plain(text, details) == "river bank")
    end,
    ["notes/annotations"] = function(notes)
        local a, b = { note = "a" }, { note = "b" }
        local indices, next_note = notes.navigate({ b, a }, { a, { note = "deleted" }, b }, 3, 1, 1)
        assert(#indices == 2 and indices[1] == 2 and next_note == 2 and indices[next_note] == 1)
    end,
    ["notes/editor"] = function(editor)
        assert(editor.action("", true, true) == "cancel")
        assert(editor.action("", false, true, "old") == "remove-marker")
        assert(editor.action("", false, false, "old") == "clear-text")
    end,
    ["pdf/selection"] = function(selection)
        local pages = selection.visiblePages{
            pos0 = { page = 2 }, pos1 = { page = 4 },
            ext = { [2] = page, [3] = selection.blankPage(3), [4] = { pboxes = page.pboxes } },
        }
        assert(#pages == 2 and pages[1] == 2 and pages[2] == 4)
    end,
    ["platform/locale"] = function(migrate)
        local profile = { language = "ru", layouts = {}, migration_date = 20210831 }
        local settings = {}
        for _, change in ipairs(migrate(profile)) do settings[change[1]] = change[2] end
        assert(settings.language == "C" and settings.keyboard_layouts[2] == "ru")
        assert(settings.kindle_content_locale == "ru" and profile.language == "ru")
    end,
    ["selection/annotations"] = function(notes)
        local marker, write = notes.item(page, { saved_color = "red" }, true, "none")
        assert(not write and marker.drawer == "none" and not marker.color and marker.pboxes == page.pboxes)
    end,
    ["selection/placement"] = function(placement)
        local a, b = { width = 32, height = 40 }, { width = 62, height = 40 }
        local widths, total = placement.gridWidths({ a, b, a }, 2)
        assert(total == 104 and widths[1] == 40 and widths[2] == 62 and widths[3] == total)
    end,
    ["ui/action-refresh"] = function(refresh)
        local y, h = refresh.pixelRows(3.5, 42)
        assert(y == 3 and h == 43 and not refresh.pixelRows(3, 42))
    end,
    ["ui/quote-pan"] = function(pan)
        local delta
        local gesture = { ges = "swipe", direction = "north", pos = { y = 52 }, end_pos = { y = 14 } }
        local session = pan.new(1, function() return 7 end, function(offset, dy) assert(offset == 7) delta = dy end)
        assert(session:handle(gesture, function() return true end) and delta == -38)
    end,
    ["vocabulary/viewer-layout"] = function(layout)
        local saved, incoming = layout.comparison(99, 90, 20)
        assert(saved == 79 and incoming == 20)
    end,
    ["vocabulary/storage/definition"] = function(definition)
        local card = loadCore("vocabulary/card")
        local old, current = { id = "a", word = "river", note = "old" }, { id = "a", word = "river", note = "edit" }
        local edit = { id = "a", word = "river", note = "new" }
        assert(definition.validate(card, edit, old))
        local result, reason = definition.plan(card, edit, old, current)
        assert(result == false and reason == "changed_card")
    end,
    ["vocabulary/storage/reconciliation"] = function(rules)
        local sql = rules.deletionConflict({ "id", "word", "title_id", "note" }, "live", "remote")
        assert(sql:find("(card.word, card.note) IS NOT (base.word, base.note)", 1, true))
    end,
    ["vocabulary/storage/sync-policy"] = function(policy)
        assert(policy.validValidator("webdav", '"a"') and not policy.validValidator("webdav", 'W/"a"'))
        assert(policy.canRetry(412, true, 2) and not policy.canRetry(412, true, 3))
    end,
    ["koassistant_action_slots"] = function(slots)
        local retired = slots.retire(14)
        assert(retired.text == "" and slots.number(retired.ui_id) == 14 and not slots.number("ui_014"))
    end,
    ["koassistant_book_sources"] = function(sources)
        local message = { role = "user", content = "Define a.b" }
        message.book_sources = sources.ranges(message.content, { { kind = "book", text = "a.b" } })
        local preview = sources.preview({ message, message }, "user")
        assert(#preview == 1 and preview[1].text == "a.b" and preview[1].kind == "book")
    end,
    ["koassistant_history_rules"] = function(history)
        local answer, prompt = history.lastAnswer({
            { role = "user", content = "Define" }, { role = "user", content = "river", is_context = true },
            { role = "assistant", content = "A stream" },
        })
        assert(answer == "A stream" and prompt == "Define")
    end,
    ["koassistant_request"] = function(request)
        local shown = { features = { compact_view = true, dictionary_context = "river" } }
        request.remember(shown, { id = "quick_define" })
        local retry = request.rerun(shown, { id = "explain" })
        assert(retry.features._original_context == "river" and not retry.features.compact_view)
        assert(shown.features.compact_view)
    end,
    ["koassistant_stream_response"] = function(response)
        local stream = response.new()
        local text, trace = stream.parse("<think>trace</think> reply")
        assert(text == "reply" and trace == "trace")
    end,
}

local count = 0
for name, check in pairs(cases) do
    local core, env = loadCore(name)
    local ok, problem = pcall(setfenv(check, env), core)
    assert(ok, name .. ": " .. tostring(problem))
    count = count + 1
end
print("Isolated core contracts verified: " .. count)
