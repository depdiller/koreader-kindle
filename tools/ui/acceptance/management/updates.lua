local controls = ...
local ui = controls.ui
local settings = controls.settings
local top = controls.top
local replace = controls.replace

return function(plugin, probe)
    local version = assert(require("koassistant_update_checker").getCurrentVersion())
    plugin:showAbout()
    local about = top("KOAssistant Plugin")
    assert(about.text:find(version, 1, true) and about.text:find("Gesture Support", 1, true))
    probe(settings, "assistant-about", version)
    ui:close(about)
    for _, ok in ipairs({true, false}) do
        replace(require("ui/network/manager"), "runWhenOnline", function(_, fn) fn() end, function()
            replace(require("koassistant_async_pipe"), "start", function(_, callback)
                callback(ok, ok and ('[{"tag_name":"v' .. version .. '"}]') or "timeout")
                return function() end
            end, function() plugin:checkForUpdates() end)
        end)
        local result = top(ok and "You are running the latest version" or "Failed to check for updates (timed out)")
        probe(settings, ok and "update-current" or "update-timeout", result.text)
        ui:close(result)
    end
end
