local Words = dofile("addons/modules/kindlehf/vocabulary/words.lua")

local function unexpected()
    error("Unexpected read")
end

local function unavailable()
    return nil, "busy"
end

local function counts()
    return { count = 4, due = 3 }
end

local function empty()
    return {}
end

local matches = { { id = "a", word = "run" }, { id = "b", word = "run" } }
local function find(query)
    assert(query == "run")
    return matches
end

assert(Words.search(nil, "", unexpected) == "unchanged")
assert(Words.search("run", "run", unexpected) == "unchanged")
local status, list = Words.search(nil, "run", find)
assert(status == "applied" and list.query == "run" and list.items == matches and list.page == 1)
assert(not next(list.selected))
list.page = 2
Words.toggle(list.selected, "b")
local failed, problem = Words.search(list.query, "other", unavailable)
assert(not failed and problem == "busy")
assert(Words.search(list.query, "other", empty) == "no_matches")
assert(not Words.search(list.query, nil, unavailable))
assert(list.query == "run" and list.page == 2 and list.items == matches and list.selected.b)
local cleared, full = Words.search(list.query, "", function(query)
    assert(query == nil)
    return {}
end)
assert(cleared == "applied" and not full.query and full.page == 1 and not next(full.selected))
assert(Words.load(full, counts, unexpected) == "filtered")
assert(Words.load(full, function() return { count = 0 } end, unexpected) == "empty")

-- Page changes reuse rows. A failed refresh must not destroy the previous selection.
local ready, due = Words.load(list, counts, unexpected)
assert(ready == "ready" and due == 3)
assert(Words.load(list, unavailable, unexpected) == "error")
Words.toggle(list.selected, "a")
local confirmed = Words.selectedIds(list.selected)
Words.toggle(list.selected, "a")
table.sort(confirmed)
assert(table.concat(confirmed, ",") == "a,b" and not list.selected.a and list.selected.b)
list.items = nil
list.selected.hidden = true
assert(Words.load(list, counts, unavailable) == "error")
assert(list.query == "run" and list.page == 2 and list.selected.b and list.selected.hidden)
assert(Words.load(list, counts, find) == "ready")
assert(list.items == matches and list.page == 2 and list.selected.b and not list.selected.hidden)

-- A removed last match clears the search, even if the unfiltered read must be retried.
list.items = nil
local reads = 0
assert(Words.load(list, counts, function(query)
    reads = reads + 1
    if reads == 1 then
        assert(query == "run")
        return {}
    end
    assert(query == nil)
    return nil, "busy"
end) == "error")
assert(reads == 2 and list.page == 1 and not list.query and not list.items and not next(list.selected))
assert(Words.load(list, counts, function(query)
    assert(query == nil)
    return matches
end) == "ready")

local pages, page, first, last = Words.pageRange(11, 5, 4)
assert(pages == 3 and page == 3 and first == 11 and last == 11)
assert(Words.step(page, pages, 1) == 1 and Words.step(1, pages, -1) == 3)
pages, page, first, last = Words.pageRange(5, 5, 3)
assert(pages == 1 and page == 1 and first == 1 and last == 5)
assert(Words.step(page, pages, -1) == 1)
print("Words search, selection, reload and pagination verified")

local function navigation()
    for _, case in ipairs({
        {"back", "close", "words"}, {"south", "close", "words"},
        {"north", "consume", "consume"}, {"west", "next", "consume"}, {"east", "previous", "consume"},
        {"northwest", "system", "system"}, {"northeast", "system", "system"},
        {"southwest", "system", "system"}, {"southeast", "system", "system"},
    }) do
        assert(Words.navigation("list", case[1]) == case[2], case[1])
        assert(Words.navigation("card", case[1]) == case[3], case[1])
    end
end
navigation()
