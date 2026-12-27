local _ = require("koassistant_gettext")
local Schema = require("koassistant.reading.parser.schema")

local DetailEntries = {}

function DetailEntries.person(parts, item)
    local name = item.name or _("Unknown")
    local role = item.role or ""
    if role ~= "" then
        table.insert(parts, name .. " (" .. role .. ")")
    else
        table.insert(parts, name)
    end
    table.insert(parts, "")

    local aliases = Schema.array(item.aliases)
    if aliases and #aliases > 0 then
        table.insert(parts, _("Also known as:") .. " " .. table.concat(aliases, ", "))
        table.insert(parts, "")
    end

    if item.description and item.description ~= "" then
        table.insert(parts, item.description)
        table.insert(parts, "")
    end

    local connections = Schema.array(item.connections)
    if connections and #connections > 0 then
        table.insert(parts, _("Connections:") .. " " .. table.concat(connections, ", "))
    end
end

function DetailEntries.place(parts, item)
    table.insert(parts, item.name or _("Unknown"))
    table.insert(parts, "")
    if item.description and item.description ~= "" then
        table.insert(parts, item.description)
        table.insert(parts, "")
    end
    if item.details and item.details ~= "" then
        table.insert(parts, _("Details:") .. " " .. item.details)
        table.insert(parts, "")
    end
    local sig = item.significance or item.importance
    if sig and sig ~= "" then
        table.insert(parts, _("Significance:") .. " " .. sig)
        table.insert(parts, "")
    end
    local refs = Schema.array(item.references)
    if refs and #refs > 0 then
        table.insert(parts, _("References:") .. " " .. table.concat(refs, ", "))
    end
end

function DetailEntries.idea(parts, item)
    table.insert(parts, item.name or _("Unknown"))
    table.insert(parts, "")
    if item.description and item.description ~= "" then
        table.insert(parts, item.description)
        table.insert(parts, "")
    end
    if item.evidence and item.evidence ~= "" then
        table.insert(parts, _("Evidence:") .. " " .. item.evidence)
        table.insert(parts, "")
    end
    if item.significance and item.significance ~= "" then
        table.insert(parts, _("Significance:") .. " " .. item.significance)
        table.insert(parts, "")
    end
    local refs = Schema.array(item.references)
    if refs and #refs > 0 then
        table.insert(parts, _("References:") .. " " .. table.concat(refs, ", "))
    end
end

function DetailEntries.term(parts, item)
    table.insert(parts, item.term or _("Unknown"))
    table.insert(parts, "")
    if item.definition and item.definition ~= "" then
        table.insert(parts, item.definition)
    end
end

function DetailEntries.event(parts, item)
    local event = item.event or _("Unknown")
    local chapter = item.chapter or ""
    if chapter ~= "" then
        table.insert(parts, chapter .. ": " .. event)
    else
        table.insert(parts, event)
    end
    table.insert(parts, "")
    if item.significance and item.significance ~= "" then
        table.insert(parts, item.significance)
        table.insert(parts, "")
    end
    local characters = Schema.array(item.characters) or Schema.array(item.references)
    if characters and #characters > 0 then
        table.insert(parts, _("Characters:") .. " " .. table.concat(characters, ", "))
    end
end

return DetailEntries
