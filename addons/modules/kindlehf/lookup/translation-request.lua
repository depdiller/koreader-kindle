local Request = {}

-- An in-flight query can outlive the book. Revalidate before any UI effect,
-- including the dialog for an interrupted or malformed response.
function Request.run(context, ports)
    ports.hideMenu(context)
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
        started = true
        if context.from_book and not ports.reader(context) then return end
        ports.wrap(function() Request.run(context, ports) end)
    end
    if not ports.defer(run) then
        run()
    elseif not started then
        -- Wi-Fi may be cancelled without ever invoking the deferred callback.
        ports.clearHighlight(context, ports.reader(context), true)
    end
end

return Request
