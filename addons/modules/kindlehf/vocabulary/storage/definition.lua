-- Validate the caller's snapshot before opening the database. A stale snapshot
-- returns false, whereas malformed input and a missing row return nil.
local Definition = {}

function Definition.validate(Card, entry, expected)
    if expected ~= nil or entry.id ~= nil then
        if not entry.id or not expected or not expected.id then return nil, "missing_card" end
        if entry.id ~= expected.id then return false, "changed_card" end
    end
    if not Card.nonblank(entry.word) or not Card.nonblank(entry.note) then return nil, "missing_definition" end
    return true
end

-- Resolve the write against the row read inside BEGIN IMMEDIATE. Review-only
-- changes do not invalidate a snapshot and editing just the note preserves them.
function Definition.plan(Card, entry, expected, current, readSource, isComplete)
    if entry.id then
        if not current or current.word ~= entry.word then return nil, "missing_card" end
        if expected.id ~= current.id or not Card.sameContent(current, expected) then
            return false, "changed_card"
        end
        if not entry.source then
            if not isComplete(current) then return nil, "missing_source" end
            return "edit"
        end
    end
    if not readSource(entry.source) then return nil, "missing_source" end
    return entry.id and "replace" or "insert"
end

return Definition
