local Request = {}

-- A deferred or interruptible translation can outlive its source book.
local function current(context, ports)
    return not context.from_book or ports.reader(context)
end

function Request.run(context, ports)
    if not current(context, ports) then return end
    ports.hideMenu(context)
    if not current(context, ports) then return end
    local completed, result, source, target = ports.query(context.original)
    local reader = ports.reader(context)
    if context.from_book and not reader then return end

    local translated, details, display
    if completed then translated, details, display = ports.format(result) end
    if not translated then
        ports.clearHighlight(context, reader)
        ports.failure(completed)
        return
    end

    context.translation = translated
    context.details = details
    local detected = type(result[3]) == "string" and result[3] or source
    ports.show(reader, context, detected, target, display)
end

function Request.schedule(context, ports)
    local started = false
    local function run()
        if started then return end
        started = true
        if not current(context, ports) then return end
        ports.wrap(function() Request.run(context, ports) end)
    end
    if not ports.defer(run) then
        run()
    elseif not started and current(context, ports) then
        -- Wi-Fi may be cancelled without ever invoking the deferred callback.
        ports.clearHighlight(context, ports.reader(context), true)
    end
end

return Request
