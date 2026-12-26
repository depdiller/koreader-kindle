local Library = {}

-- The saved choice takes effect on restart. The current FileManager may differ.
function Library.selected(installed, disabled, enabled)
    if installed and not disabled and (enabled == nil or enabled == true) then
        return "simpleui"
    end
    return "standard"
end

-- Standard only disables the plugin. Preserve its own preference until re-enabled.
function Library.choose(selected, requested)
    if selected == requested then return end
    if requested == "simpleui" then return { enable_simpleui = true } end
    if requested == "standard" then return { disable_simpleui = true } end
end

return Library
