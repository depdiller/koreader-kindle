-- A rotation can replace the window while keeping this exact conversation.
local function stale(previous, history, active)
    return previous and active ~= previous
        and (not active or not history or active._message_history ~= history)
end

return function(previous, history, current, source, windows, retry)
    local answer = {}

    function answer.start()
        if history then history._regenerating = true end
    end

    function answer.finish()
        if history then history._regenerating = nil end
        local active = windows.active()
        local expired = stale(previous, history, active)
        if current and not current() then expired = true end
        if not previous and source and not windows.shown(source) then expired = true end
        return active, expired
    end

    function answer.replace(active)
        if previous then windows.dismiss(active) end
    end

    function answer.failure(active, err, partial, stopped)
        local message = err or windows.unknown()
        if previous then
            windows.failed(active, { err = message, partial = partial, stopped = stopped, retry = retry })
        elseif partial then
            windows.partial(partial, {
                err = message, stopped = stopped,
                retry = function() retry(nil) end,
            })
        else
            windows.error(message)
        end
    end

    return answer
end
