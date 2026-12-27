local _ = require("koassistant_gettext")
local Schema = require("koassistant.reading.parser.schema")

local DetailSections = {}

function DetailSections.engagement(parts, item)
    if item.patterns and item.patterns ~= "" then
        table.insert(parts, _("Patterns:") .. " " .. item.patterns)
        table.insert(parts, "")
    end
    local notable = Schema.array(item.notable_highlights)
    if notable then
        table.insert(parts, _("Notable highlights:"))
        for _idx, h in ipairs(notable) do
            if type(h) == "table" then
                local passage = h.passage or ""
                local why = h.why_notable or ""
                if passage ~= "" then
                    table.insert(parts, "- \"" .. passage .. "\"")
                    if why ~= "" then
                        table.insert(parts, "  " .. why)
                    end
                end
            elseif type(h) == "string" and h ~= "" then
                table.insert(parts, "- " .. h)
            end
        end
        table.insert(parts, "")
    end
    if item.connections and item.connections ~= "" then
        table.insert(parts, _("Connections:") .. " " .. item.connections)
    end
end

function DetailSections.position(parts, item, category_key)
    if item.summary and item.summary ~= "" then
        table.insert(parts, item.summary)
        table.insert(parts, "")
    end
    local conflicts = Schema.array(item.conflicts)
    if conflicts and #conflicts > 0 then
        table.insert(parts, _("Active conflicts:"))
        for _idx, c in ipairs(conflicts) do
            table.insert(parts, "- " .. c)
        end
        table.insert(parts, "")
    end
    local questions = Schema.array(item.questions) or Schema.array(item.questions_addressed)
    if questions and #questions > 0 then
        local label = category_key == "current_position"
            and _("Questions addressed:") or _("Unanswered questions:")
        table.insert(parts, label)
        for _idx, q in ipairs(questions) do
            table.insert(parts, "- " .. q)
        end
        table.insert(parts, "")
    end
    local building = Schema.array(item.building_toward)
    if building and #building > 0 then
        table.insert(parts, _("Building toward:"))
        for _idx, b in ipairs(building) do
            table.insert(parts, "- " .. b)
        end
    end
end

function DetailSections.conclusion(parts, item)
    if item.summary and item.summary ~= "" then
        table.insert(parts, item.summary)
        table.insert(parts, "")
    end
    -- Fiction fields
    local resolutions = Schema.array(item.resolutions)
    if resolutions and #resolutions > 0 then
        table.insert(parts, _("Resolutions:"))
        for _idx, r in ipairs(resolutions) do
            table.insert(parts, "- " .. r)
        end
        table.insert(parts, "")
    end
    local themes_resolved = Schema.array(item.themes_resolved)
    if themes_resolved and #themes_resolved > 0 then
        table.insert(parts, _("Themes resolved:"))
        for _idx, t in ipairs(themes_resolved) do
            table.insert(parts, "- " .. t)
        end
        table.insert(parts, "")
    end
    -- Non-fiction fields
    local key_findings = Schema.array(item.key_findings)
    if key_findings and #key_findings > 0 then
        table.insert(parts, _("Key findings:"))
        for _idx, f in ipairs(key_findings) do
            table.insert(parts, "- " .. f)
        end
        table.insert(parts, "")
    end
    local implications = Schema.array(item.implications)
    if implications and #implications > 0 then
        table.insert(parts, _("Implications:"))
        for _idx, i in ipairs(implications) do
            table.insert(parts, "- " .. i)
        end
        table.insert(parts, "")
    end
end

return DetailSections
