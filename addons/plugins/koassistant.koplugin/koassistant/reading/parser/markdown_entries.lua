local Schema = require("koassistant.reading.parser.schema")

local MarkdownEntries = {}

function MarkdownEntries.summary(lines, cat)
    -- Current state / conclusion: render inline
    local state = cat.items[1]
    if state.summary and state.summary ~= "" then
        table.insert(lines, state.summary)
        table.insert(lines, "")
    end
    -- current_state fields
    local s_conflicts = Schema.array(state.conflicts)
    if s_conflicts and #s_conflicts > 0 then
        for _idx2, c in ipairs(s_conflicts) do
            table.insert(lines, "- " .. c)
        end
        table.insert(lines, "")
    end
    local s_questions = Schema.array(state.questions) or Schema.array(state.questions_addressed)
    if s_questions and #s_questions > 0 then
        for _idx2, q in ipairs(s_questions) do
            table.insert(lines, "- " .. q)
        end
        table.insert(lines, "")
    end
    local s_building = Schema.array(state.building_toward)
    if s_building and #s_building > 0 then
        for _idx2, b in ipairs(s_building) do
            table.insert(lines, "- " .. b)
        end
        table.insert(lines, "")
    end
    -- conclusion fields (fiction)
    local s_resolutions = Schema.array(state.resolutions)
    if s_resolutions and #s_resolutions > 0 then
        for _idx2, r in ipairs(s_resolutions) do
            table.insert(lines, "- " .. r)
        end
        table.insert(lines, "")
    end
    local s_themes = Schema.array(state.themes_resolved)
    if s_themes and #s_themes > 0 then
        for _idx2, t in ipairs(s_themes) do
            table.insert(lines, "- " .. t)
        end
        table.insert(lines, "")
    end
    -- conclusion fields (non-fiction)
    local s_findings = Schema.array(state.key_findings)
    if s_findings and #s_findings > 0 then
        for _idx2, f in ipairs(s_findings) do
            table.insert(lines, "- " .. f)
        end
        table.insert(lines, "")
    end
    local s_implications = Schema.array(state.implications)
    if s_implications and #s_implications > 0 then
        for _idx2, i in ipairs(s_implications) do
            table.insert(lines, "- " .. i)
        end
        table.insert(lines, "")
    end
end

return MarkdownEntries
