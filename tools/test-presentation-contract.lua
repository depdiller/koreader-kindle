local Card = dofile("addons/modules/kindlehf/vocabulary/presentation.lua")

local function intervals()
    for _, case in ipairs({
        {-1, "now"}, {0, "now"}, {1, "seconds", 1}, {59, "seconds", 59},
        {60, "minutes", 1}, {3599, "minutes", 59}, {3600, "hours", 1},
        {86399, "hours", 23}, {86400, "days", 1}, {86401, "days", 2},
    }) do
        local unit, value = Card.interval(case[1])
        assert(unit == case[2] and value == case[3], "interval at " .. case[1])
    end
end

local function navigation()
    local cards = {{id = "B"}, {id = "A"}, {id = "C"}}
    for _, case in ipairs({
        {"B", 2, -1, 1}, {"A", 1, 1, 3}, {"C", 1, 1, 3},
        {"removed", 2, 1, 2}, {"removed", 4, -1, 3},
    }) do
        assert(Card.position(cards, case[1], case[2], case[3]) == case[4], case[1])
    end
    assert(Card.position({}, "removed", 1, 1) == nil)
end

local function citations()
    local function mark(word) return "[" .. word .. "]" end
    local source = {"book", "doc", 1, "went", "Original", ""}
    for _, case in ipairs({
        {before = "I", after = "home", source = source, quote = "I [went] home", title = "Original"},
        {before = "I ", after = " home", highlight = "went", quote = "I [went] home"},
        {after = "home", quote = "[go] home"}, {before = "   ", after = "\n"},
        {before = "   ", after = "\n", source = source, title = "Original"},
    }) do
        local item = {word = "go", highlight = case.highlight, book_title = "Book",
            prev_context = case.before, next_context = case.after}
        local quote, title, origin = Card.citation(item, case.source, mark)
        assert(quote == case.quote and title == (case.title or "Book") and origin == case.source)
    end
end

intervals()
navigation()
citations()
