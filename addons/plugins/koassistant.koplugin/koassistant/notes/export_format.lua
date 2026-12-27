-- Chat and artifact exports share labels, with different headings and separators.
local Format = {}

local function field(lines, markdown, name, value)
    local label = markdown and ("**" .. name .. ":**") or (name .. ":")
    table.insert(lines, label .. " " .. value)
end

local function books(lines, md, data)
    if data.books_info and #data.books_info > 0 then
        table.insert(lines, md and "**Books:**" or "Books:")
        for i, book in ipairs(data.books_info) do
            local book_line = string.format('%d. "%s"', i, book.title or "Unknown")
            if book.authors and book.authors ~= "" then
                book_line = book_line .. " by " .. book.authors
            end
            table.insert(lines, book_line)
        end
    elseif data.book_title then
        local book = string.format('"%s"', data.book_title)
        if data.book_author and data.book_author ~= "" then book = book .. " by " .. data.book_author end
        field(lines, md, "Book", book)
    elseif data.document_path and data.document_path ~= ""
            and data.document_path ~= "__GENERAL_CHATS__" and data.document_path ~= "__MULTI_BOOK_CHATS__" then
        field(lines, md, "Document", data.document_path)
    end
end

local function header(lines, md, data)
    local title = data.title or "Chat"
    table.insert(lines, md and "# " .. title or title)
    field(lines, md, "Date", data.date or "Unknown")
    books(lines, md, data)
    if data.domain and data.domain ~= "" then field(lines, md, "Domain", data.domain) end
    if data.tags and #data.tags > 0 then field(lines, md, "Tags", table.concat(data.tags, ", ")) end
    field(lines, md, "Model", data.model or "Unknown")
    local launch = data.launch_context
    if launch and launch.title then
        local source = string.format('"%s"', launch.title)
        if launch.author then source = source .. " by " .. launch.author end
        field(lines, md, "Launched from", source)
    end
    table.insert(lines, "")
end

--- Build minimal context line for Q+A mode
-- Format: [Action • model] - minimal since notes have implicit book context
-- @param data table export data
-- @return string context line
local function buildContextLine(data)
    local action = data.title or "Chat"
    local model = data.model or "Unknown"
    return string.format("[%s • %s]", action, model)
end

--- Generate formatted text based on content and style settings
-- @param data table with: messages, model, title, date, book_title, book_author, books_info,
--                         domain, tags, launch_context, last_response, document_path (fallback)
-- @param content string: "full" | "qa" | "full_qa" | "response" | "everything"
--   - response: AI response only
--   - qa: Highlighted text + Question + Response (minimal context line)
--   - full_qa: All context messages + Highlighted text + Question + Response (no book metadata)
--   - full: Book metadata + Highlighted text + Question + Response (no context messages)
--   - everything: Book metadata + All context messages + All messages
-- @param style string: "markdown" | "text"
-- @return string formatted export text
function Format.chat(data, content, style, truncate)
    -- Response only - no styling needed, just raw text
    if content == "response" then
        return data.last_response or ""
    end

    local is_md = (style == "markdown")
    local result = {}

    -- Q+A and Full Q+A modes: Add minimal context line before messages
    if content == "qa" or content == "full_qa" then
        local context_line = buildContextLine(data)
        if context_line then
            table.insert(result, context_line)
            table.insert(result, "")
        end
    end
    if content == "full" or content == "everything" then header(result, is_md, data) end

    -- For Full/Full_QA/Everything: Show highlighted text separately from user messages
    -- This represents what the user selected (distinct from typed input)
    if (content == "full" or content == "full_qa" or content == "everything") and data.highlighted_text and data.highlighted_text ~= "" then
        if is_md then
            table.insert(result, "### Highlighted")
            table.insert(result, data.highlighted_text)
        else
            table.insert(result, "Highlighted:")
            table.insert(result, data.highlighted_text)
        end
        table.insert(result, "")
    end

    -- Messages (for "full", "qa", "full_qa", and "everything" content types)
    local messages = data.messages or {}
    -- Include context messages for "everything" and "full_qa" modes
    local include_context = (content == "everything" or content == "full_qa")
    -- Truncate context messages in "everything" mode (they can contain huge book text)
    local truncate_content = (content == "everything")
    for _idx, msg in ipairs(messages) do
        -- Skip context messages unless "everything" mode
        if include_context or not msg.is_context then
            local role = msg.role or "unknown"
            local display_role = (role == "assistant") and "KOAssistant" or role:gsub("^%l", string.upper)
            -- Truncate context messages in "everything" mode
            local msg_content = msg.content or ""
            if truncate_content and msg.is_context then
                msg_content = truncate(msg_content)
            end
            if is_md then
                table.insert(result, "### " .. display_role)
                table.insert(result, msg_content)
            else
                table.insert(result, display_role .. ":")
                table.insert(result, msg_content)
            end
            table.insert(result, "")
        end
    end

    return table.concat(result, "\n")
end

--- Format cached content (X-Ray, Summary, Analysis) for export
-- @param content string The cached content (result)
-- @param metadata table { cache_type, book_title, book_author, progress_decimal, model, timestamp, used_highlights, used_annotations }
-- @param style string "markdown" or "text"
-- @return string Formatted export content
function Format.artifact(content, metadata, style, date)
    local is_md = (style == "markdown")
    local result = {}

    -- Cache type display names
    local type_names = {
        xray = "X-Ray",
        section_xray = "Section X-Ray",
        summary = "Summary",
        analyze = "Analysis",
        pinned = "Pinned Artifact",
    }
    local type_name = type_names[metadata.cache_type] or metadata.cache_type or "Cache"

    local title = is_md and "# " .. type_name or string.upper(type_name)
    if metadata.scope_label then title = title .. ": " .. metadata.scope_label end
    if metadata.book_title then title = title .. " — " .. metadata.book_title end
    if not is_md then table.insert(result, string.rep("=", 40)) end
    table.insert(result, title)
    if not is_md then table.insert(result, string.rep("=", 40)) end
    table.insert(result, "")

    if metadata.book_author and metadata.book_author ~= "" then
        field(result, is_md, "Author", metadata.book_author)
    end
    if metadata.scope_page_summary then
        local scope = (metadata.scope_label or "") .. " (" .. metadata.scope_page_summary .. ")"
        field(result, is_md, "Scope", scope)
    end
    if metadata.timestamp then field(result, is_md, "Generated", date("%Y-%m-%d", metadata.timestamp)) end
    if metadata.model and metadata.model ~= "" then field(result, is_md, "Model", metadata.model) end
    if metadata.progress_decimal then
        local percent = math.floor(metadata.progress_decimal * 100 + 0.5)
        field(result, is_md, "Coverage", percent .. "%")
    end
    if metadata.used_highlights == true or metadata.used_annotations == true then
        field(result, is_md, "Includes highlights", "Yes")
    end

    table.insert(result, "")
    table.insert(result, is_md and "---" or string.rep("-", 40))
    table.insert(result, "")
    table.insert(result, content or "")
    return table.concat(result, "\n")
end

return Format
