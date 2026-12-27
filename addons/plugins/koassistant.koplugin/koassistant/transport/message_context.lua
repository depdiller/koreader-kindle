local replace_placeholder = require("koassistant.transport.placeholder")

local function books(parts, user_prompt, data)
    -- Multi-book context with {count} and {books_list} substitution
    if data.books_info then
        local count = #data.books_info
        local books_list = {}
        for i, book in ipairs(data.books_info) do
            local book_str = string.format('%d. "%s"', i, book.title or "Unknown Title")
            if book.authors and book.authors ~= "" then
                book_str = book_str .. " by " .. book.authors
            end
            table.insert(books_list, book_str)
        end
        user_prompt = replace_placeholder(user_prompt, "{count}", tostring(count))
        user_prompt = replace_placeholder(user_prompt, "{books_list}", table.concat(books_list, "\n"))
    elseif data.book_context then
        -- Fallback: use pre-formatted book context if books_info not available
        table.insert(parts, "[Context]")
        table.insert(parts, data.book_context)
        table.insert(parts, "")
    end
    return user_prompt
end

local function book(parts, user_prompt, data, logger)
    -- Book context: add book info and substitute template variables
    if data.book_metadata then
        local metadata = data.book_metadata
        -- Add book context so AI knows which book we're discussing
        table.insert(parts, "[Context]")
        local book_info = string.format('Book: "%s"', metadata.title or "Unknown")
        if metadata.author and metadata.author ~= "" then
            book_info = book_info .. " by " .. metadata.author
        end
        table.insert(parts, book_info)
        table.insert(parts, "")
        -- Replace template variables in user prompt using replace_placeholder (avoids gsub escaping issues)
        if logger then
            logger.info("MessageBuilder: BOOK CONTEXT - substituting {title} with:", metadata.title or "Unknown")
        end
        user_prompt = replace_placeholder(user_prompt, "{title}", metadata.title or "Unknown")
        user_prompt = replace_placeholder(user_prompt, "{author}", metadata.author or "")
        user_prompt = replace_placeholder(user_prompt, "{author_clause}", metadata.author_clause or "")
        user_prompt = replace_placeholder(user_prompt, "{doi_clause}", metadata.doi_clause or "")
    elseif data.book_context then
        -- Fallback: use pre-formatted book context string if metadata not available
        table.insert(parts, "[Context]")
        table.insert(parts, data.book_context)
        table.insert(parts, "")
    end
    return user_prompt
end

local function selection(parts, user_prompt, data, sources)
    -- Check if prompt already includes {highlighted_text} - if so, don't duplicate in context
    local prompt_has_highlight_var = user_prompt:find("{highlighted_text}", 1, true) ~= nil

    -- Build context section
    -- Only include highlighted_text in context if the prompt doesn't already have the variable
    local has_context = data.book_title or (data.highlighted_text and not prompt_has_highlight_var)

    if has_context then
        table.insert(parts, "[Context]")

        -- Add book info if available (controlled by include_book_context flag)
        if data.book_title then
            table.insert(parts, string.format('From "%s"%s',
                data.book_title,
                (data.book_author and data.book_author ~= "") and (" by " .. data.book_author) or ""))
        end

        -- Inject request prefix before selected text (e.g., X-Ray source framing)
        if data.request_prefix then
            if data.book_title then
                table.insert(parts, "")  -- Spacing after book info
            end
            table.insert(parts, data.request_prefix)
        end

        -- Add highlighted text only if not already in prompt template
        if data.highlighted_text and not prompt_has_highlight_var then
            if data.book_title or data.request_prefix then
                table.insert(parts, "")  -- Add spacing if book info or prefix was shown
            end
            table.insert(parts, "Selected text:")
            table.insert(parts, '"' .. data.highlighted_text .. '"')
            sources.record(data.selection_source, data.highlighted_text)
        end
        table.insert(parts, "")
    end

    -- Support template variables using replace_placeholder (avoids gsub escaping issues)
    if data.book_title then
        user_prompt = replace_placeholder(user_prompt, "{title}", data.book_title or "Unknown")
        user_prompt = replace_placeholder(user_prompt, "{author}", data.book_author or "")
        user_prompt = replace_placeholder(user_prompt, "{author_clause}",
            (data.book_author and data.book_author ~= "") and (" by " .. data.book_author) or "")
        user_prompt = replace_placeholder(user_prompt, "{doi_clause}", data.doi_clause or "")
    end
    if data.highlighted_text then
        user_prompt = sources.insert(user_prompt, "{highlighted_text}", data.highlighted_text,
            data.selection_source, data.highlighted_text)
    end
    return user_prompt
end

return function(parts, context, user_prompt, data, sources, logger)
    if logger then
        logger.info("MessageBuilder: Entering context switch, context=", context)
    end
    if context == "multi_book" or context == "multi_file_browser" then
        user_prompt = books(parts, user_prompt, data)
    elseif context == "book" or context == "file_browser" then
        user_prompt = book(parts, user_prompt, data, logger)
    elseif context ~= "general" then
        user_prompt = selection(parts, user_prompt, data, sources)
    end
    table.insert(parts, "[Request]")
    table.insert(parts, sources.resolve(user_prompt))

    -- Add additional user input if provided
    if data.additional_input and data.additional_input ~= "" then
        table.insert(parts, "")
        table.insert(parts, "[Additional user input]")
        table.insert(parts, data.additional_input)
    end
end
