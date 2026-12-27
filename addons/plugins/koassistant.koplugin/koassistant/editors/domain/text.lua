local DomainText = {}

-- Convert filename to display name (snake_case to Title Case)
-- e.g., "islamic_studies" -> "Islamic Studies"
local function filenameToDisplayName(filename)
    return filename:gsub("_", " "):gsub("(%a)([%w]*)", function(first, rest)
        return first:upper() .. rest
    end)
end

-- Parse metadata from HTML comments
-- Returns: metadata table and content with comments stripped
local function parseMetadata(text)
    local metadata = {}

    -- Extract metadata from HTML-style comments <!-- ... -->
    for comment in text:gmatch("<!%-%-(.-)%-%->") do
        -- Parse key: value pairs
        for line in comment:gmatch("[^\n]+") do
            local key, value = line:match("^%s*([^:]+):%s*(.+)%s*$")
            if key and value then
                key = key:lower():gsub("^%s*", ""):gsub("%s*$", "")
                value = value:gsub("^%s*", ""):gsub("%s*$", "")
                metadata[key] = value
            end
        end
    end

    -- Remove HTML-style comments <!-- ... -->
    local stripped = text:gsub("<!%-%-.-%-%->\n?", "")

    return metadata, stripped
end

-- Parse a domain file
-- Returns: { name = "Display Name", context = "...", metadata = {...} } or nil
function DomainText.parse(content, id, source)
    if not content or content == "" then
        return nil
    end

    local name, context

    -- Check for markdown heading on first line
    local first_line, rest = content:match("^([^\n]*)\n(.*)$")
    if not first_line then
        -- Single line file
        first_line = content
        rest = ""
    end

    local heading = first_line:match("^#%s*(.+)%s*$")
    if heading then
        name = heading
        context = rest
    else
        -- No heading found, use filename as name
        name = filenameToDisplayName(id)
        context = content
    end

    -- Parse and strip metadata comments from context
    local metadata, stripped = parseMetadata(context)
    context = stripped

    -- Trim whitespace from context
    context = context:match("^%s*(.-)%s*$") or ""

    if context == "" then
        return nil
    end

    return {
        name = name,
        context = context,
        metadata = metadata,  -- Tokens, Notes, etc.
        external = true,  -- Mark as loaded from external file
        source = source or "folder",
    }
end

return DomainText
