return function(title, author, document_path)
    -- Extract filename as fallback for missing title metadata
    -- This gives AI something meaningful instead of "Unknown Title"
    local filename_fallback = nil
    if document_path then
        filename_fallback = document_path:match("([^/\\]+)$")  -- Get filename (Unix or Windows path)
        if filename_fallback then
            filename_fallback = filename_fallback:gsub("%.[^%.]+$", "")  -- Remove extension
            filename_fallback = filename_fallback:gsub("[_-]", " ")  -- Convert separators to spaces
        end
    end
    -- Normalize multi-author strings (KOReader stores as newline-separated)
    if author and author:find("\n") then
        author = author:gsub("\n", ", ")
    end
    return {
        title = (title and title ~= "") and title or filename_fallback or "Unknown",
        author = (author and author ~= "") and author or ""  -- Empty, not "Unknown" - less confusing for AI
    }
end
