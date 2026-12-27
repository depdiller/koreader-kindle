local Schema = require("koassistant.reading.parser.schema")

local MarkdownSections = {}

function MarkdownSections.person(lines, cat)
    for _idx2, char in ipairs(cat.items) do
        local entry = "**" .. (char.name or "Unknown") .. "**"
        local desc_parts = {}
        if char.role and char.role ~= "" then
            table.insert(desc_parts, char.role)
        end
        if char.description and char.description ~= "" then
            table.insert(desc_parts, char.description)
        end
        if #desc_parts > 0 then
            entry = entry .. " — " .. table.concat(desc_parts, ". ")
        end
        table.insert(lines, entry)

        local c_aliases = Schema.array(char.aliases)
        if c_aliases and #c_aliases > 0 then
            table.insert(lines, "*(Also known as: " .. table.concat(c_aliases, ", ") .. ")*")
        end
        local c_connections = Schema.array(char.connections)
        if c_connections and #c_connections > 0 then
            table.insert(lines, "*Connections: " .. table.concat(c_connections, ", ") .. "*")
        end
        table.insert(lines, "")
    end
end

function MarkdownSections.place(lines, cat)
    for _idx2, loc in ipairs(cat.items) do
        local entry = "**" .. (loc.name or "Unknown") .. "**"
        local desc = loc.description or ""
        local sig = loc.significance or loc.importance or ""
        local detail_parts = {}
        if desc ~= "" then table.insert(detail_parts, desc) end
        if loc.details and loc.details ~= "" then table.insert(detail_parts, loc.details) end
        if sig ~= "" then table.insert(detail_parts, sig) end
        if #detail_parts > 0 then
            entry = entry .. " — " .. table.concat(detail_parts, ". ")
        end
        table.insert(lines, entry)
        local l_refs = Schema.array(loc.references)
        if l_refs and #l_refs > 0 then
            table.insert(lines, "*References: " .. table.concat(l_refs, ", ") .. "*")
        end
        table.insert(lines, "")
    end
end

function MarkdownSections.idea(lines, cat)
    for _idx2, theme in ipairs(cat.items) do
        local entry = "**" .. (theme.name or "Unknown") .. "**"
        if theme.description and theme.description ~= "" then
            entry = entry .. " — " .. theme.description
        end
        if theme.evidence and theme.evidence ~= "" then
            entry = entry .. " " .. theme.evidence
        end
        if theme.significance and theme.significance ~= "" then
            entry = entry .. " " .. theme.significance
        end
        table.insert(lines, entry)
        local t_refs = Schema.array(theme.references)
        if t_refs and #t_refs > 0 then
            table.insert(lines, "*References: " .. table.concat(t_refs, ", ") .. "*")
        end
        table.insert(lines, "")
    end
end

function MarkdownSections.term(lines, cat)
    for _idx2, term in ipairs(cat.items) do
        local entry = "**" .. (term.term or "Unknown") .. "**"
        if term.definition and term.definition ~= "" then
            entry = entry .. " — " .. term.definition
        end
        table.insert(lines, entry)
        table.insert(lines, "")
    end
end

function MarkdownSections.event(lines, cat)
    for _idx2, event in ipairs(cat.items) do
        local prefix = ""
        if event.chapter and event.chapter ~= "" then
            prefix = "**" .. event.chapter .. ":** "
        else
            prefix = "- "
        end
        local entry = prefix .. (event.event or "Unknown")
        if event.significance and event.significance ~= "" then
            entry = entry .. " — " .. event.significance
        end
        local e_characters = Schema.array(event.characters) or Schema.array(event.references)
        if e_characters and #e_characters > 0 then
            entry = entry .. " [" .. table.concat(e_characters, ", ") .. "]"
        end
        table.insert(lines, "- " .. entry)
    end
    table.insert(lines, "")
end

function MarkdownSections.engagement(lines, cat)
    local engagement = cat.items[1]
    if engagement.patterns and engagement.patterns ~= "" then
        table.insert(lines, engagement.patterns)
        table.insert(lines, "")
    end
    local r_notable = Schema.array(engagement.notable_highlights)
    if r_notable and #r_notable > 0 then
        for _idx2, h in ipairs(r_notable) do
            if type(h) == "table" then
                local passage = h.passage or ""
                local why = h.why_notable or ""
                if passage ~= "" then
                    table.insert(lines, "- \"" .. passage .. "\"")
                    if why ~= "" then
                        table.insert(lines, "  " .. why)
                    end
                end
            elseif type(h) == "string" and h ~= "" then
                table.insert(lines, "- " .. h)
            end
        end
        table.insert(lines, "")
    end
    if engagement.connections and engagement.connections ~= "" then
        table.insert(lines, "*" .. engagement.connections .. "*")
        table.insert(lines, "")
    end
end

return MarkdownSections
