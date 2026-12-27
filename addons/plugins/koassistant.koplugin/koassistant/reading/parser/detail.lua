local _ = require("koassistant_gettext")
local Schema = require("koassistant.reading.parser.schema")
local DetailEntries = require("koassistant.reading.parser.detail_entries")
local DetailSections = require("koassistant.reading.parser.detail_sections")

local Detail = {}

--- Format a single item's detail text for display
--- @param item table The item entry
--- @param category_key string The category key
--- @return string detail Formatted detail text
function Detail.formatItemDetail(item, category_key)
    local parts = {}
    if category_key == "characters" or category_key == "key_figures" or category_key == "referenced_works" then
        DetailEntries.person(parts, item)
    elseif category_key == "locations" or category_key == "core_concepts"
        or category_key == "key_concepts" or category_key == "foundations"
        or category_key == "methodology" or category_key == "figures_data" then
        DetailEntries.place(parts, item)
    elseif category_key == "themes" or category_key == "arguments" or category_key == "findings" then
        DetailEntries.idea(parts, item)
    elseif category_key == "lexicon" or category_key == "terminology" or category_key == "technical_terms" then
        DetailEntries.term(parts, item)
    elseif category_key == "timeline" or category_key == "argument_development" then
        DetailEntries.event(parts, item)
    elseif category_key == "reader_engagement" then
        DetailSections.engagement(parts, item)
    elseif category_key == "current_state" or category_key == "current_position" then
        DetailSections.position(parts, item, category_key)
    elseif category_key == "conclusion" then
        DetailSections.conclusion(parts, item)
    end

    -- Show aliases for any category that has them (characters/key_figures handle it above)
    if category_key ~= "characters" and category_key ~= "key_figures" then
        local aliases = Schema.array(item.aliases)
        if aliases and #aliases > 0 then
            table.insert(parts, "")
            table.insert(parts, _("Also known as:") .. " " .. table.concat(aliases, ", "))
        end
    end

    return table.concat(parts, "\n")
end

return Detail
