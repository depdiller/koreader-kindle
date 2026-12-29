local Request = {}

local function current(context, ports)
    if context.from_book and not ports.reader(context) then return false end
    return not context.is_current or context.is_current()
end

-- Check again inside the coroutine and after the interruptible query. A stale
-- request must neither show an error nor clear the next word's highlight.
function Request.run(context, ports)
    if not current(context, ports) then return end
    ports.hideMenu(context)
    if not current(context, ports) then return end
    local completed, result, source, target = ports.query(context.original)
    if not current(context, ports) then return end
    local reader = ports.reader(context)

    local translated, details, display
    if completed then translated, details, display = ports.format(result) end
    if not translated then
        if context.on_failure then context.on_failure() end
        if not context.pinned then ports.clearHighlight(context, reader) end
        ports.failure(completed)
        return
    end

    context.translation = translated
    context.details = details
    local detected = type(result[3]) == "string" and result[3] or source
    context.source_lang = detected
    context.target_lang = target
    ports.show(reader, context, detected, target, display)
end

function Request.schedule(context, ports)
    local started, resume = false, nil
    local function run()
        if started then return end
        started = true
        if resume and not resume() then return end
        if not current(context, ports) then return end
        ports.wrap(function() Request.run(context, ports) end)
    end
    if not ports.defer(run) then
        run()
    elseif not started and context.on_defer and current(context, ports) then
        resume = context.on_defer()
    elseif not started and not context.pinned and current(context, ports) then
        -- Wi-Fi may be cancelled without ever invoking the deferred callback.
        ports.clearHighlight(context, ports.reader(context), true)
    end
end

return Request
