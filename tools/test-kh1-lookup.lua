local dir = "addons/modules/kindlehf/lookup/"
local Toolbar = dofile(dir .. "dictionary-toolbar.lua")
local Definition = dofile(dir .. "dictionary-selection.lua")
local Source = dofile(dir .. "source.lua")
local Format = dofile(dir .. "translation-format.lua")
local Request = dofile(dir .. "translation-request.lua")
local Commands = dofile(dir .. "translation-commands.lua")

local function toolbar()
    local ai = { compact_label = "Ask AI" }
    local other = { id = "extension" }
    local buttons = {
        { { id = "prev_dict" }, other, { id = "close" } },
        { { id = "next_dict" }, ai, { id = "vocabulary" } },
    }
    local groups = Toolbar.group(buttons, 2)
    assert(groups.navigate and groups.actions[1] == ai and not ai.text)
    assert(#groups.rows == 1 and #groups.rows[1] == 1 and groups.rows[1][1] == other)
    assert(not Toolbar.group(buttons, 1).navigate)

    local function plan(width) return Toolbar.fit(width, 50, 2, true, 110, 70) end
    local exact = plan(286)
    assert(exact.vocab_width == 110 and exact.assistant_width == 70)
    local odd = plan(289)
    assert(odd.vocab_width == 111 and odd.assistant_width == 72)
    assert(plan(285).separate_vocab and plan(285).assistant_width == 181)
    assert(plan(174).assistant_width == 70 and plan(173).separate_assistant)
    local pair = Toolbar.fit(300, 50, 2, false, 170, 80, true)
    assert(pair.vocab_width == 170 and pair.assistant_width == 128)
end

local function definition()
    local selection, reader, popup = {}, {}, {}
    local entry = { word = "running" }
    local close, refresh, writes = 0, 0, 0
    local commands = Definition.commands({
        word = entry.word, entry = entry, headword = "run", reader = reader, text = "move fast",
    }, {
        source = function() return selection end,
        popup = function() return popup end,
        close = function() close = close + 1 end,
        refresh = function() refresh = refresh + 1 end,
        save = function(word, text, owner, range, options)
            assert(word == entry.word and text == "move fast" and owner == reader and range == selection)
            assert(options.entry == entry and options.owner == popup)
            assert(options.definition_kind == "dictionary" and options.definition_word == "run")
            writes = writes + 1
            if writes == 2 then options.on_saved() end
        end,
    })
    assert(writes == 0)
    commands.save_definition()
    assert(writes == 1 and close == 0 and refresh == 0)
    commands.save_definition()
    assert(writes == 2 and close == 1 and refresh == 1)
    assert(Source.dictionaryWord("run", " \trunning\n fast ") == "running fast")
    assert(Source.dictionaryWord("run", " \n") == "run")
end

local style = { PTF_HEADER = "#", PTF_BOLD_START = "<", PTF_BOLD_END = ">" }
local function identity(text) return text end
local function parse(result) return Format.parse(result, identity, style) end

local function formatting()
    local text, details, display = parse({
        [1] = { { "fast", [4] = "fast" }, { "runner" } },
        [6] = { { "noun", [3] = { { "sprinter" }, false } } },
        [13] = { { "noun", { { "a person" } } } },
    })
    assert(text == "fast runner")
    assert(details == "Romanization\nfast\n\nAlternate translations:\nnoun\n• sprinter\n\nDefinition:\nnoun\n• a person")
    assert(display == "#<fast runner>\n\n<Romanization>\nfast\n\n<Alternate translations:>\nnoun\n• sprinter\n\n<Definition:>\nnoun\n• a person")
    assert(Format.plain(text, details) == text .. "\n\n" .. details)
    assert(not parse({ { { "  " } } }) and not parse({ false }))
    assert(not select(3, parse({ { { "a>b" } } })))
    assert(select(3, parse({ { { "a\nb" } } })) == "#a\nb")
    for _, length in ipairs({ 96, 97 }) do
        local word = ("a"):rep(length)
        assert(select(3, parse({ { { word } } })) == (length == 96 and "#<" .. word .. ">" or "#" .. word))
    end
end

local function translate(mode)
    local selection = { pos0 = 1, pos1 = 2 }
    local reader = { document = {}, highlight = { selected_text = selection } }
    local context = Source.translationContext("Run", "Run", reader, true)
    assert(Source.dictionarySelection(reader, reader.document, reader.highlight, selection, reader) == selection)
    local events, resume = {}, nil
    local function emit(event) events[#events + 1] = event end
    Request.schedule(context, {
        reader = function(snapshot) return Source.liveReader(snapshot, reader) end,
        defer = function(run)
            if mode == "sync" then run() return true end
            if mode == "twice" then run() run() return true end
            if mode == "offline" then reader.document = {} return true end
            if mode == "wifi" then resume = run return true end
            return false
        end,
        clearHighlight = function(snapshot, live, detach)
            assert(Source.activeHighlight(snapshot, live))
            emit(detach and "detach" or "clear")
        end,
        hideMenu = function()
            emit("hide")
            if mode == "closed_menu" then reader.document = {} end
        end,
        wrap = function(run)
            if mode == "closed" then reader.document = {} end
            run()
        end,
        query = function(text)
            assert(text == "Run")
            emit("query")
            if mode == "late" then reader.document = {} end
            local response = { { { "courir" } }, [3] = "en" }
            return mode ~= "cancel", mode == "error" and {} or response, "auto", "fr"
        end,
        format = parse,
        failure = function(completed) emit(completed and "failed" or "cancelled") end,
        show = function(live, snapshot, from, to, display)
            assert(live == reader and snapshot.translation == "courir" and display == "#<courir>")
            emit(from .. "-" .. to)
        end,
    })
    if resume then
        reader.document = {}
        resume()
    end
    return table.concat(events, " ")
end

local function nestedLookup()
    local selection = { pos0 = 1, pos1 = 2 }
    local reader = { document = {}, highlight = { selected_text = selection } }
    local context = Source.translationContext("Run", "Run", reader, true)
    local parent, cleared, opened = {}, false, false
    local commands = Commands.selection(context, "courir", {
        owner = parent,
        clear = function() cleared = true end,
        reader = function(snapshot) return Source.liveReader(snapshot, reader) end,
        source = Source.vocabularySelection,
        capture = function(word, live, range, owner)
            assert(cleared and live == reader and range == selection)
            return { entry = { word = word }, parent = owner }
        end,
        lookup = function(live, word, origin)
            assert(live == reader and word == "courir" and origin.entry.word == "Run" and origin.parent == parent)
            opened = true
        end,
    })
    assert(not opened)
    commands.lookup_selection()
    assert(opened)
    opened = false
    reader.document = {}
    commands.lookup_selection()
    assert(not opened)
end

local function translationCommands()
    local closed = false
    local ports = { close = function() closed = true end }
    local minimal = Commands.dock(nil, ports, identity)
    assert(#minimal == 1 and minimal[1].text == "Close")
    minimal[1].callback()
    assert(closed)
    ports.open_original = function() end
    ports.copy = function() end
    ports.selection = function() return { { id = "book_note" } }, { { id = "cancel_selection" } } end
    local normal = Commands.dock(nil, ports, identity)
    assert(#normal == 2 and normal[1].id == "read_full_original" and normal[2].id == "copy_translation")
    local selected = Commands.dock("run", ports, identity)
    assert(#selected == 3 and selected[1].id == "read_full_original")
    assert(selected[2].id == "book_note" and selected[3].id == "cancel_selection")

    local copied
    local context = { original = "Run", translation = "Courir", details = "verbe" }
    local menu = Commands.menu(context, {
        full_text = function() return Format.plain(context.translation, context.details) end,
        copy = function(text) copied = text end,
        settings = function() end,
    }, identity)
    assert(#menu == 4 and menu[4].text == "Text settings…")
    menu[2].callback()
    assert(copied == "Run\n\nCourir")
    menu[3].callback()
    assert(copied == "Run\n\nCourir\n\nverbe")
end

translationCommands()
toolbar()
definition()
formatting()
nestedLookup()
assert(translate("sync") == "hide query en-fr")
assert(translate("twice") == "hide query en-fr")
assert(translate("offline") == "")
assert(translate("closed") == "")
assert(translate("closed_menu") == "hide")
assert(translate("wifi") == "detach")
assert(translate("late") == "hide query")
assert(translate("error") == "hide query clear failed")
assert(translate("cancel") == "hide query clear cancelled")
print("KH1 lookup contracts passed")
