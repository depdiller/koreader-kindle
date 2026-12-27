local Schema = require("koassistant.reading.parser.schema")
local Categories = require("koassistant.reading.parser.categories")
local MarkdownEntries = require("koassistant.reading.parser.markdown_entries")
local MarkdownSections = require("koassistant.reading.parser.markdown_sections")

local Markdown = {}

--- Render structured X-Ray data to readable markdown
--- Produces output matching the established X-Ray style for display in chat and {xray_cache_section}
--- @param data table Parsed X-Ray JSON
--- @param title string Book title (optional, for header)
--- @param progress string Reading progress e.g. "42%" (optional, for header)
--- @return string markdown Rendered markdown text
function Markdown.renderToMarkdown(data, title, progress)
    local lines = {}

    -- Header
    local header = "# Reader's Companion"
    if title and title ~= "" then
        header = header .. ": " .. title
    end
    if progress and progress ~= "" then
        if progress == "Complete" or progress == "100%" then
            header = header .. " (Complete)"
        else
            header = header .. " (Through " .. progress .. ")"
        end
    end
    table.insert(lines, header)
    table.insert(lines, "")

    local type_label
    if Schema.isAcademic(data) then
        type_label = "ACADEMIC"
    elseif Schema.isFiction(data) then
        type_label = "FICTION"
    else
        type_label = "NON-FICTION"
    end
    table.insert(lines, "**Type: " .. type_label .. "**")
    table.insert(lines, "")

    local categories = Categories.getCategories(data)
    for _idx, cat in ipairs(categories) do
        if cat.items and #cat.items > 0 then
            table.insert(lines, "## " .. cat.label)
            if cat.key == "current_state" or cat.key == "current_position" or cat.key == "conclusion" then
                MarkdownEntries.summary(lines, cat)
            elseif cat.key == "characters" or cat.key == "key_figures" or cat.key == "referenced_works" then
                MarkdownSections.person(lines, cat)
            elseif cat.key == "locations" or cat.key == "core_concepts"
                or cat.key == "key_concepts" or cat.key == "foundations"
                or cat.key == "methodology" or cat.key == "figures_data" then
                MarkdownSections.place(lines, cat)
            elseif cat.key == "themes" or cat.key == "arguments" or cat.key == "findings" then
                MarkdownSections.idea(lines, cat)
            elseif cat.key == "lexicon" or cat.key == "terminology" or cat.key == "technical_terms" then
                MarkdownSections.term(lines, cat)
            elseif cat.key == "timeline" or cat.key == "argument_development" then
                MarkdownSections.event(lines, cat)
            elseif cat.key == "reader_engagement" then
                MarkdownSections.engagement(lines, cat)
            end
        end
    end

    return table.concat(lines, "\n")
end

return Markdown
