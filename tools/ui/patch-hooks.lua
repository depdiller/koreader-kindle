local ReaderUI = require("apps/reader/readerui")
local FileManager = require("apps/filemanager/filemanager")
local UIManager = require("ui/uimanager")
local userpatch = require("userpatch")
local screen = require("device").screen
local time = require("ui/time")

local audit = assert(_G.KINDLE_PATCH_AUDIT)
local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local metrics = assert(io.open(output .. "/memory.tsv", "w"))
-- Opening the library can fork a helper. It must not flush a copy of
-- Book A's header and sample when it exits.
assert(metrics:setvbuf("no"))
metrics:write("stage\trss_kib\tlua_kib\n")
local show, prepare
local expected = {
    ["23-koa-popup.lua"] = "koassistant",
    ["27-vocab-anki.lua"] = "vocabbuilder",
}

-- The single-card distribution migrated the database after plugin construction.
-- Later releases expose the notes API directly and have no callback in patch 26.
local profile = assert(io.open(output .. "/profile.json", "r"))
local source = require("json").decode(profile:read("*a")).source
profile:close()
if source == "32335ffe8b81827dc6cb5f74f382a474c0b8328d" then
    expected["26-vocab-notes.lua"] = "vocabbuilder"
end
for file, plugin in pairs(audit.registration) do
    assert(expected[file] == plugin, "Unexpected plugin registration for " .. file)
end

local function expect(what, lookup, ready)
    local deadline = time.now() + time.s(15)
    local function step()
        local ok, err = xpcall(function()
            local owner = lookup()
            if owner and UIManager:getTopmostVisibleWidget() == owner then
                ready(owner)
            elseif time.now() < deadline then
                UIManager:scheduleIn(0.05, step)
            else
                error("Hook scenario did not reach " .. what)
            end
        end, debug.traceback)
        if not ok then
            io.stderr:write(err .. "\n")
            UIManager:quit(1)
        end
    end
    UIManager:tickAfterNext(step)
end

local function verify_owner(owner)
    local created = assert(audit.created[audit.stage], "No plugins were constructed for " .. audit.stage)
    local callbacks = assert(audit.calls[audit.stage], "No callbacks ran for " .. audit.stage)
    for name in pairs(expected) do
        assert(audit.registration[name] == expected[name], "Missing registered callback for " .. name)
        local plugin = assert(created[expected[name]], "Missing plugin for " .. audit.stage)
        assert(callbacks[name] == plugin.class and plugin.instance.ui == owner,
            "The callback did not reach the plugin for the current window")
    end
    local notes = assert(package.loaded.vocab_notes, "Missing Vocabulary notes API")
    assert(type(notes.resolveSource) == "function", "Missing Vocabulary source resolver")
    local vocabulary = created.vocabbuilder.class
    if vocabulary.showVocabularyWidget then
        prepare = prepare or vocabulary.prepareVocabularyWidget
        assert(type(prepare) == "function" and vocabulary.prepareVocabularyWidget == prepare,
            "Vocabulary did not keep its class hook across plugin recreation")
        assert(UIManager.show == audit.show, "Vocabulary replaced UIManager.show")
    else
        -- The original distribution hooks all windows once per process.
        show = show or UIManager.show
        assert(show ~= audit.show and UIManager.show == show, "Unexpected legacy Vocabulary hook")
    end
    local proc = assert(io.open("/proc/self/status"))
    local rss = assert(proc:read("*a"):match("VmRSS:%s+(%d+)"))
    proc:close()
    assert(metrics:write(audit.stage, "\t", rss, "\t", collectgarbage("count"), "\n"))
    audit.record("ready", "window", "correct-owner")
end

expect("book A", function() return ReaderUI.instance end, function(book)
    verify_owner(book)
    for name, loaded in pairs(userpatch.execution_status) do
        assert(loaded, "Patch failed to load: " .. name)
    end
    local book_a = book.document.file
    local book_b = book_a .. ".hooks-sibling.txt"
    local file = assert(io.open(book_b, "w"))
    assert(file:write("A different book for the plugin hook test.\n"))
    assert(file:close())

    -- The first measurement must be visible outside the writer before
    -- the owner transition. Keep the final exact-order check independent.
    local published = assert(io.open(output .. "/memory.tsv", "r"))
    local header, sample = published:read("*l", "*l")
    assert(published:close())
    assert(header == "stage\trss_kib\tlua_kib" and sample and sample:match("^book%-a\t"),
        "Book A memory sample was not published before opening the library")
    audit.stage = "library"
    book:onHome()
    expect("the library", function() return FileManager.instance end, function(library)
        assert(audit.closed[book] == 1 and not UIManager:isWidgetShown(book))
        verify_owner(library)
        for _, item in ipairs(library.file_chooser.item_table) do
            if item.path == book_b then
                audit.stage = "book-b"
                library.file_chooser:onMenuSelect(item)
                expect("book B", function() return ReaderUI.instance end, function(other)
                    assert(other ~= book and other.document.file == book_b)
                    verify_owner(other)
                    for _, name in ipairs({ "vocabbuilder", "koassistant" }) do
                        assert(audit.created["book-a"][name].instance ~= audit.created["book-b"][name].instance,
                            "Book B reused a plugin from closed Book A")
                    end
                    UIManager:forceRePaint()
                    screen:shot(output .. "/highlight.png")
                    audit.stage = "cleanup"
                    other:onClose(false)
                    assert(audit.closed[other] == 1 and not UIManager:isWidgetShown(other))
                    assert(metrics:close())
                    audit.finish()
                    print("KINDLE_UI_TEST_OK")
                    UIManager:quit(0)
                end)
                return
            end
        end
        error("Book B was not present in the library")
    end)
end)
