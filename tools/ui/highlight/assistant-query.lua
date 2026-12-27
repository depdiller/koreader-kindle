-- One dispatcher keeps the outer answer fixture active while a saved chat
-- tests its own failure and retry. Never load a plugin during test bootstrap.
local current

local function dispatch(...)
    assert(current, "Unexpected KOAssistant request outside its local fixture")
    return current(...)
end

-- Both pinned ZIPs captured one query for all dialogs and a separate one
-- for saved chats. Current modules read transport.query at call time.
local function redirect(previous, replacement)
    local function captured(fn)
        if type(fn) ~= "function" then return end
        for index = 1, debug.getinfo(fn, "u").nups do
            local _, value = debug.getupvalue(fn, index)
            if value == previous then
                debug.setupvalue(fn, index, replacement)
                return
            end
        end
    end
    local dialogs = package.loaded.koassistant_dialogs
    if type(dialogs) == "table" then captured(dialogs.launchArtifactChat) end
    -- History may first load inside a fixture and capture dispatch directly.
    local history = package.loaded.koassistant_chat_history_dialog
    if type(history) == "table" then captured(history.continueChat) end
end

return function(query)
    assert(type(query) == "function")
    local outer = current
    local transport, config, original, validate, bypassed
    if not outer then
        transport = require("koassistant_gpt_query")
        config = require("koassistant_config_helper")
        original, validate = assert(transport.query), assert(config.validate)
        -- Every real query validates before it can call a provider. Fail even
        -- if a caller catches the error from an unredirected legacy closure.
        config.validate = function()
            bypassed = true
            error("KOAssistant bypassed the local query fixture")
        end
        transport.query = dispatch
        redirect(original, dispatch)
    end
    current = query
    local restored = false
    return function()
        if restored then return end
        assert(current == query, "KOAssistant fixtures restored out of order")
        restored = true
        current = outer
        if outer then return end
        transport.query, config.validate = original, validate
        redirect(dispatch, original)
        assert(not bypassed, "KOAssistant attempted a real provider request")
    end
end
