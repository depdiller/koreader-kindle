-- Run from the repository root with luajit tools/test-kh1-vocab.lua.
local function core(name)
    local file = assert(loadfile("addons/modules/kindlehf/vocabulary/" .. name .. ".lua"))
    return setfenv(file, {
        math = math, table = table, string = string, type = type, pcall = pcall, error = error,
        ipairs = ipairs, pairs = pairs, setmetatable = setmetatable,
    })()
end

local function noop() end
local function unexpected() error("unexpected port call") end

local layout = core("viewer-layout")
for _, case in ipairs({
    { 20, 200, 20, 81 }, { 200, 20, 81, 20 }, { 200, 200, 50, 51 }, { 20, 20, 20, 20 },
}) do
    local saved, incoming = layout.comparison(101, case[1], case[2])
    assert(saved == case[3] and incoming == case[4])
end
assert(layout.quote(100, 25, 30) == 75 and layout.quote(100, 150, 30) == 45)
local offset = layout.offset({ w = 80, h = 70 }, 100, 100, { x = 70, y = 0, w = 80, h = 50 }, nil, true, 6)
assert(offset.x == 10 and offset.y == -9)

local function ownerWrites()
    local save = core("save-definition")
    local active, reads, writes, refreshed = {}, 0, 0, 0
    local notes = {
        capture = function(word, text) return { word = word, note = text } end,
        getCards = function() reads = reads + 1 return {} end,
        saveDefinition = function(entry, expected)
            assert(expected and entry.id == expected.id or not expected and entry.source == "book")
            writes = writes + 1
            return true
        end,
    }
    local ports = { notes = notes, active = function(owner) return owner == active end, report = unexpected }
    local function submit(owner, expected)
        save("word", "new", nil, nil, {
            owner = owner, expected = expected, success_message = false,
            entry = not expected and { source = "book" } or nil,
            on_saved = function() refreshed = refreshed + 1 end,
        }, ports)
    end
    local card = { word = "word", id = 4 }
    submit({})
    submit({}, card)
    assert(reads == 0 and writes == 0 and refreshed == 0)
    submit(active)
    submit(active, card)
    assert(reads == 1 and writes == 2 and refreshed == 2)
end

local function replacement()
    local save = core("save-definition")
    local original = { word = "word", source = "book", note = "old" }
    local displayed = { id = "card", word = "word", note = "saved" }
    local comparison, notice, closed
    local ports = {
        notes = {
            getCards = function() return { displayed } end,
            saveDefinition = function(entry, expected)
                assert(entry.id == "card" and expected == displayed and entry.note == "new")
                assert(entry.source == "book" and entry.definition_kind == "dictionary")
                return nil, "changed_card"
            end,
        },
        compare = function(_, _, _, spec)
            comparison = spec
            return true
        end,
        active = function() return true end,
        close = function(dialog) closed = dialog end,
        report = function(status) notice = status end,
    }
    save("word", "new", nil, nil, {
        source_entry = original, definition_kind = "dictionary", on_saved = unexpected,
    }, ports)
    assert(comparison and not notice and not closed and not comparison.entry.id)
    original.source = "different"
    comparison.save(displayed, "panel")
    assert(closed == "panel" and notice == "conflict")
    assert(original.note == "old" and not original.definition_kind and not comparison.entry.id)
end
local function navigation()
    local first, second = { id = 1 }, { id = 2 }
    local cards = { first, second }
    local shown, deleted, permit, closed = nil, nil, false, 0
    local ports = {
        notes = function() return { getCards = function() return cards end } end,
        canOpen = function() return true end, position = core("presentation").position,
        refreshWords = noop, refreshOwner = noop, readFailed = unexpected,
        show = function(item, _, _, _, actions, nav)
            shown = { item = item, actions = actions, nav = nav }
            return shown
        end,
        close = function(viewer)
            assert(viewer == shown)
            closed = closed + 1
        end,
        scrollPosition = function(viewer) return viewer.offset end,
        deleteCards = function(ids)
            if not permit then return nil end
            assert(#ids == 1 and ids[1] == 2)
            cards, deleted = { first }, ids[1]
            return true
        end,
    }
    ports.active = function(viewer) return viewer == shown end
    local session = core("card-session")(ports)
    assert(session.open("word", {}) and shown.item == first)
    local previous = shown.nav
    shown.offset = 37
    shown.nav.show(1)
    assert(not previous.show(1))
    assert(shown.nav.new_definition_position == 37 and shown.item == second)
    shown.actions.delete(shown)
    assert(closed == 0 and shown.item == second)
    permit = true
    shown.actions.delete(shown)
    assert(deleted == 2 and closed == 1 and shown.item == first and shown.nav.count == 1)
    local reads, writes, edited, editorClosed, save = 0, 0
    ports.notes = function() return { getCardById = function() return edited or first end } end
    ports.active = function(dialog) return dialog == "editor" end
    ports.input = function()
        reads = reads + 1
        return "changed"
    end
    ports.edit = function(expected, text, dialog, saved)
        writes = writes + 1
        if writes == 1 then return end
        if writes == 2 then save(dialog) end -- re-entry during a successful retry
        assert(expected == first and dialog == "editor")
        edited = { id = first.id, note = text }
        saved()
    end
    ports.closeEditor = function(dialog) editorClosed = dialog end
    session.openById(1, {})
    save = shown.actions.editor(shown)
    save("closed")
    assert(reads == 0 and writes == 0)
    save("editor")
    assert(not editorClosed and writes == 1)
    save("editor")
    save("editor")
    assert(reads == 2 and writes == 2)
    assert(editorClosed == "editor" and shown.item == edited and shown.item.note == "changed")
end

local function review()
    local item = { id = 2, note = "old" }
    local calls, shown, changed = 0, false, false
    local widget = {
        _clearContent = noop, _clearReviewWidgets = noop, _renderList = noop,
        _showReviewCard = function(self, card, line) self.card, self.line = card, line end,
        _reviewChanged = function() changed = true end,
        _renderSchedule = function(self) self.completed = true end,
        _confirmDelete = function(self, count, remove) assert(count == 1) self.remove = remove end,
    }
    local ports = {
        Review = core("review"), Words = core("words"), warn = unexpected,
        now = function() return 67 end, shown = function() return shown end,
        summary = function() return { count = 2, due = 1 } end,
        getWords = function() return { { id = 1 }, item } end,
        getDueCardIds = function(time) assert(time == 67) return { 2 } end,
        getReviewCard = function(id, time) assert(id == 2 and time == 67) return item end,
        saveReview = function(card, grade)
            assert(card == item and grade)
            calls = calls + 1
            if calls == 1 then return nil end
            if calls == 2 then
                item = { id = 2, note = "new" }
                return false
            end
            return true
        end,
        deleteCards = function(ids) assert(#ids == 1 and ids[1] == 2) return nil end,
    }
    core("session")(widget, ports)
    core("words-commands")(widget, ports)
    widget:_populateItems()
    widget:_toggleListSelection(item)
    widget:_deleteSelectedItems()
    widget:_selectAll()
    assert(not widget.remove() and widget._list_selected[1] and widget._list_selected[2])
    widget:_startReview()
    widget:_revealAnswer(item, 12)
    widget:_reviewAnswer(true, item)
    assert(calls == 0 and widget.line == 12)
    shown = true
    widget:_reviewAnswer(true, item)
    assert(calls == 1 and widget._review.revealed and widget.line == 12)
    widget:_reviewAnswer(true, item)
    assert(changed and widget.card.note == "new" and not widget._review.revealed)
    widget:_revealAnswer(item, 1)
    widget:_reviewAnswer(true, item)
    assert(widget.completed and calls == 3 and widget._review.stats.total == 1)
    widget:_backToWords()
    assert(widget._view_mode == "list" and not widget._review.item)
end

local function passage()
    local preview = dofile("addons/modules/kindlehf/ui/page-preview.lua")
    local handles, renders, wait = {}, 0, 0
    local requests = preview.newRequests({ cancelPageThumbnailRequests = noop }, {
        unschedule = noop, scheduleIn = noop,
    })
    local view = {
        requests = requests, sourceAvailable = function(self) return not self.lost end,
        viewportChanged = noop, loading = noop, releasePage = noop,
        display = function(_, page, tile, available)
            assert(page == 2 and not tile and not available)
            renders = renders + 1
        end,
    }
    core("passage")(view, {
        active = function() return true end,
        request = function(_, page, _, finish) handles[page] = finish end,
        waitForVSync = function() wait = wait + 1 end,
        neighbor = function(self, step) return self.page + step end,
    })
    view:loadPage(1)
    view:turn(1)
    handles[1]({}, nil, true)
    assert(wait == 0 and renders == 0)
    view.lost = true
    handles[2]({}, nil, true)
    assert(wait == 1 and renders == 1)
    view.lost = false
    view:loadPage(3)
    view:onCloseWidget()
    handles[3]({}, nil, true)
    assert(not requests.pending and wait == 1 and renders == 1)
end

ownerWrites()
replacement()
navigation()
review()
passage()
print("Vocabulary layout, replacement, navigation, review and passage contracts passed")
