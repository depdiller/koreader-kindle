local Metadata = {}

-- Sanitize a string for use as a filename
-- Strips filesystem-unsafe characters, control chars, collapses whitespace
-- @param name string Raw name string
-- @return string|nil Sanitized name, or nil if empty
local function sanitizeFilename(name)
    if not name or name == "" then return nil end
    -- Strip filesystem-unsafe characters: <>:"/\|?* and control chars
    local safe = name:gsub('[<>:"/\\|%?%*]', "")
    safe = safe:gsub("%c", "")
    -- Collapse whitespace
    safe = safe:gsub("%s+", " ")
    -- Trim
    safe = safe:match("^%s*(.-)%s*$")
    if not safe or safe == "" then return nil end
    return safe
end

-- Quote a string for YAML value (handles colons, special chars)
-- @param str string Raw string
-- @return string Quoted YAML value
local function yamlQuote(str)
    return '"' .. str:gsub('\\', '\\\\'):gsub('"', '\\"') .. '"'
end

function Metadata.filename(document_path, doc_props)
    local title = doc_props and (doc_props.display_title or doc_props.title) or nil
    local author = doc_props and doc_props.authors or nil

    local safe_title = sanitizeFilename(title)
    local safe_author = sanitizeFilename(author)

    local stem
    if safe_author and safe_title then
        stem = safe_author .. " \u{2014} " .. safe_title  -- em dash
    elseif safe_title then
        stem = safe_title
    else
        -- Fallback to filename without extension
        stem = document_path:match("([^/]+)%.[^%.]+$") or "Notebook"
    end

    -- Length cap
    if #stem > 100 then
        stem = stem:sub(1, 100)
    end

    return stem .. ".md"
end

function Metadata.frontmatter(document_path, doc_props, created)
    local parts = {"---"}

    local title = doc_props and (doc_props.display_title or doc_props.title) or nil
    if title and title ~= "" then
        table.insert(parts, "title: " .. yamlQuote(title))
    end

    local author = doc_props and doc_props.authors or nil
    if author and author ~= "" then
        table.insert(parts, "author: " .. yamlQuote(author))
    end

    table.insert(parts, "book_path: " .. yamlQuote(document_path))
    table.insert(parts, "created: " .. created)
    table.insert(parts, "---")
    table.insert(parts, "")

    return table.concat(parts, "\n")
end

--- Strip YAML frontmatter from notebook content
--- @param content string Notebook content (may or may not have frontmatter)
--- @return string content Content with frontmatter removed
function Metadata.stripFrontmatter(content)
    if not content then return "" end
    -- Match opening --- through closing --- (YAML block)
    local stripped = content:match("^%-%-%-\n.-\n%-%-%-\n(.*)")
    return stripped or content
end

return Metadata
