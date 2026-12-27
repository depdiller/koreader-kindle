local Library = {}

-- Project: Title 2025.10-v3.6 distributed with KindleHF. Keep user replacements.
local retired = "d0ee38248c1792f8dae2ac629c8dd1d721c9d695bb51949757b2757f1c3b8209"

function Library.restoreBrowser(preference)
    if preference ~= nil then return { coverbrowser = preference or nil, projecttitle = true } end
end

-- Return removals in descending order so the loader can preserve the list identity.
function Library.scan(entries, digests)
    local result = { remove = {} }
    for i = #entries, 1, -1 do
        local entry = entries[i]
        if entry.name == "simpleui.koplugin" then
            result.simpleui = true
        elseif entry.name == "projecttitle.koplugin" and digests[i] == retired then
            result.remove[#result.remove + 1] = i
            if not entry.disabled then result.manual = true end
        end
    end
    return result
end

function Library.manualMigration(migrated, browser_disabled)
    if not migrated then return { enable_browser = browser_disabled } end
end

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

function Library.status(active, selected, key)
    if active == key then return "active" end
    if selected == key then return "pending" end
end

-- Reselecting a grid must preserve a custom variant such as mosaic_text.
function Library.sameView(current, requested)
    local grid = (current or ""):match("^mosaic_") ~= nil
    return grid == (requested == "mosaic_image")
end

return Library
