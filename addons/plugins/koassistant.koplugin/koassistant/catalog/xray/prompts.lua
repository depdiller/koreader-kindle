local book = require("koassistant.catalog.xray.book")
local paper = require("koassistant.catalog.xray.academic")
local Prompts = {}

local function build_xray_prompt(template, replacements)
    local result = template
    for key, value in pairs(replacements) do
        result = result:gsub(key, function() return value end)
    end
    return result
end

function Prompts.forBook(scope)
    return build_xray_prompt(book.template, book[scope])
end

function Prompts.forPaper(scope)
    return build_xray_prompt(paper.template, paper[scope])
end

--- Build a Section X-Ray prompt for a specific scope.
--- @param scope_label string The section label (e.g., "Part 1")
--- @param page_summary string Human-readable page range (e.g., "Ch 1–5, pp 1–120")
--- @param academic boolean|nil If true, use academic template
--- @return string prompt The fully resolved prompt
function Prompts.section(scope_label, page_summary, academic)
    local source = academic and paper or book
    local replacements = {}
    for k, v in pairs(source.section) do replacements[k] = v end
    replacements.__SCOPE_LINE__ = string.format(
        'Analyzing section "%s" (%s) of the %s.', scope_label, page_summary,
        academic and "paper" or "document")
    return build_xray_prompt(source.template, replacements)
end

return Prompts
