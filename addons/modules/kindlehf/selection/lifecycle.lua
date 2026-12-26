local Lifecycle = {}

-- A close can fail before stack removal, or after a callback opened a replacement.
function Lifecycle.afterCloseFailure(current, closing, still_shown)
    if current then return current end
    if still_shown then return closing end
end

-- A live menu owns the selection. Consume its pending dictionary clear without
-- erasing the selection, and never let a stale request cancel a newer one.
function Lifecycle.clear(menu, pending, requested)
    if requested and requested ~= pending then return "ignore" end
    if not menu then return "clear" end
    return requested and "consume" or "ignore"
end

return Lifecycle
