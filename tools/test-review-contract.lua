local Review = dofile("addons/modules/kindlehf/vocabulary/review.lua")
local review = Review.new()
local function unexpected()
    error("Unexpected storage call")
end

assert(review:start(90, function() return nil, "offline" end) == "offline")
assert(review.status == "error" and not review.queue)
assert(not review:start(95, function() return {} end))
assert(review.status == "empty" and review.stats.total == 0)

-- The queue is a snapshot of IDs. Equal words have independent answers.
assert(not review:start(100, function(cutoff)
    assert(cutoff == 100)
    return { 5, 9, 12 }
end))
local first = { id = 9, word = "run", note = "move" }
local second = { id = 12, word = "run", note = "operate" }
local reads = 0
local card, problem = review:current(function(id, cutoff)
    reads = reads + 1
    assert(cutoff == 100)
    if reads == 1 then
        assert(id == 5)
        return false
    end
    assert(id == first.id)
    return nil, "busy"
end)
assert(card == nil and problem == "busy" and review.index == 2 and not review.status)
assert(review:current(function(id, cutoff)
    assert(id == first.id and cutoff == 100)
    return first
end) == first)
assert(review:current(unexpected) == first)
assert(not review:reveal(second) and not review.revealed)
assert(review:grade(first, true, unexpected) == nil)
assert(review:reveal(first) and not review:reveal(first))

local attempts = 0
local function persist(item, remembered)
    attempts = attempts + 1
    assert(item == first and remembered)
    if attempts == 1 then return nil, "locked" end
    return true
end
local saved, err = review:grade(first, true, persist)
assert(saved == nil and err == "locked")
assert(review.item == first and review.revealed and review.index == 2 and review.stats.total == 0)
assert(review:grade(first, true, persist) and attempts == 2)
assert(review.index == 3 and not review.revealed and not review.item)
assert(review.stats.total == 1 and review.stats.correct == 1)

assert(review:current(function(id)
    assert(id == second.id)
    return second
end) == second)
assert(review:reveal(second))
assert(review:grade(first, true, unexpected) == nil)
assert(review:grade(second, false, function() return false end) == false)
assert(not review.revealed and not review.item and review.index == 3 and review.stats.total == 1)
local updated = { id = second.id, word = second.word, note = "manage" }
assert(review:current(function(id)
    assert(id == updated.id)
    return updated
end) == updated)
assert(review:grade(updated, false, unexpected) == nil)
assert(review:reveal(updated))
assert(review:grade(second, false, unexpected) == nil)
assert(review:grade(updated, false, function(item, remembered)
    assert(item == updated and remembered == false)
    return true
end))
assert(review:current(unexpected) == false and review.status == "done")
assert(review.stats.total == 2 and review.stats.correct == 1)

local other = Review.new()
assert(other.stats.total == 0 and not other.queue)
other:start(200, function() return { first.id } end)
assert(other:current(function() return first end) == first and other:reveal(first))
other:clear()
assert(not other.item and not other.queue and not other.revealed and not other.status)
assert(other:grade(first, true, unexpected) == nil and review.stats.total == 2)
print("Review preserves card IDs, retries failed writes and rejects stale answers")
