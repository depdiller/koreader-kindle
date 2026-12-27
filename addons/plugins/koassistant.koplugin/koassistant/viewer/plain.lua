local protectMarkdownCode = require("koassistant.viewer.code")

local function stripMarkdown(text, is_rtl)
    if not text then return "" end

    -- PTF (Poor Text Formatting) markers - TextBoxWidget interprets these as bold
    -- See frontend/ui/widget/textboxwidget.lua in KOReader
    local PTF_HEADER = "\u{FFF1}"      -- Put at start to signal PTF is in use
    local PTF_BOLD_START = "\u{FFF2}"  -- Start a bold sequence
    local PTF_BOLD_END = "\u{FFF3}"    -- End a bold sequence

    -- Directional marker for BiDi text (RTL headwords followed by LTR IPA/definitions)
    -- In RTL mode, skip LRM to let para_direction_rtl control paragraph direction
    local LRM = is_rtl and "" or "\u{200E}"  -- Left-to-Right Mark - resets direction after RTL text

    local result, restore_code = protectMarkdownCode(text, function(code, fence)
        return fence and ("\n" .. code .. "\n") or ("'" .. code .. "'")
    end)

    -- Tables: Remove separator rows (|---|---|), keep header and data rows
    -- Separator rows contain only |, -, :, and whitespace
    result = result:gsub("\n%s*|[%s%-:]+|[%s%-:|]*\n", "\n")

    -- Headers: Hierarchical symbols (shifted from Wikipedia-style, removing heavy full block)
    -- Header text is bolded using PTF markers for emphasis
    local header_symbols = {
        "▉",   -- H1: Seven Eighths Block (U+2589)
        "◤",   -- H2: Black Upper Left Triangle (U+25E4)
        "◆",   -- H3: Black Diamond (U+25C6)
        "✿",   -- H4: Black Florette (U+273F)
        "❖",   -- H5: Black Diamond Minus White X (U+2756)
        "·",   -- H6: Middle Dot (U+00B7)
    }
    local lines = {}
    for line in result:gmatch("([^\n]*)\n?") do
        local hashes, content = line:match("^(#+)%s*(.-)%s*$")
        if hashes and content and #content > 0 then
            local level = math.min(#hashes, 6)
            local symbol = header_symbols[level]
            -- Bold the header text for emphasis
            local bold_content = PTF_BOLD_START .. content .. PTF_BOLD_END
            -- H3+ get slight indent for hierarchy
            if level >= 3 then
                table.insert(lines, " " .. symbol .. " " .. bold_content)
            else
                table.insert(lines, symbol .. " " .. bold_content)
            end
        else
            table.insert(lines, line)
        end
    end
    result = table.concat(lines, "\n")

    -- Emphasis: Convert to PTF bold markers (TextBoxWidget renders these as actual bold!)
    -- Order matters: bold-italic first, then bold, then italic
    -- Italic becomes plain text (no italic support in PTF)

    -- Bold-italic: ***text*** or ___text___ → bold text (no italic in PTF)
    -- LRM after bold helps with RTL headwords followed by LTR content (IPA, definitions)
    result = result:gsub("%*%*%*(.-)%*%*%*", PTF_BOLD_START .. "%1" .. PTF_BOLD_END .. LRM)
    result = result:gsub("___(.-)___", PTF_BOLD_START .. "%1" .. PTF_BOLD_END .. LRM)

    -- Bold: **text** or __text__ → bold text
    result = result:gsub("%*%*(.-)%*%*", PTF_BOLD_START .. "%1" .. PTF_BOLD_END .. LRM)
    result = result:gsub("__(.-)__", PTF_BOLD_START .. "%1" .. PTF_BOLD_END .. LRM)

    -- Italic handling:
    -- *italic* with asterisks → kept as-is (visual hint for prose italics)
    -- _italic_ with underscores → bold (used for part of speech in dictionary entries)
    -- Must use word boundary patterns to avoid matching mid-word underscores (like variable_name)
    result = result:gsub("(%s)_([^_\n]+)_([%s%p])", "%1" .. PTF_BOLD_START .. "%2" .. PTF_BOLD_END .. "%3")
    result = result:gsub("(%s)_([^_\n]+)_$", "%1" .. PTF_BOLD_START .. "%2" .. PTF_BOLD_END)
    result = result:gsub("^_([^_\n]+)_([%s%p])", PTF_BOLD_START .. "%1" .. PTF_BOLD_END .. "%2")
    result = result:gsub("^_([^_\n]+)_$", PTF_BOLD_START .. "%1" .. PTF_BOLD_END)

    -- Blockquotes: > text → │ text (box drawing character)
    result = result:gsub("\n>%s*", "\n│ ")
    result = result:gsub("^>%s*", "│ ")

    -- Unordered lists: - item or * item → • item
    result = result:gsub("\n[%-]%s+", "\n• ")
    result = result:gsub("^[%-]%s+", "• ")
    -- For * lists, only at start of line (not mid-line asterisks)
    result = result:gsub("\n%*%s+", "\n• ")

    -- Horizontal rules: --- or *** or ___ → line (15 chars, subtle separator)
    local hr_line = "───────────────"
    result = result:gsub("\n%-%-%-+%s*\n", "\n" .. hr_line .. "\n")
    result = result:gsub("\n%*%*%*+%s*\n", "\n" .. hr_line .. "\n")
    result = result:gsub("\n___+%s*\n", "\n" .. hr_line .. "\n")

    -- Images: ![alt](url) → [Image: alt]
    result = result:gsub("!%[([^%]]*)%]%([^)]+%)", "[Image: %1]")

    -- Links: [text](url) → text
    result = result:gsub("%[([^%]]+)%]%([^)]+%)", "%1")

    -- Clean up multiple blank lines
    result = result:gsub("\n\n\n+", "\n\n")

    -- BiDi fix: Prepend LRM to lines containing RTL characters to establish LTR base direction
    -- Without this, lines starting with RTL text get RTL paragraph direction, reversing everything
    -- Skip in RTL mode: para_direction_rtl already sets the correct base direction
    if not is_rtl then
        -- Add LRM only to truly mixed RTL+Latin lines
        -- Pure RTL lines (even with numbers/punctuation) should align right naturally
        local rtl_pattern = "[\216-\219][\128-\191]"
        local latin_pattern = "[a-zA-Z]"  -- Latin letters indicate mixed content needing LTR base
        local header_pattern = "^%s*[▉◤◆✿❖·]"  -- Header symbols from header processing above
        local fixed_lines = {}
        for line in result:gmatch("([^\n]*)\n?") do
            -- Add LRM only to mixed RTL+Latin lines (not headers, not pure RTL)
            if line:match(rtl_pattern) and line:match(latin_pattern) and not line:match(header_pattern) then
                table.insert(fixed_lines, LRM .. line)
            else
                table.insert(fixed_lines, line)
            end
        end
        result = table.concat(fixed_lines, "\n")
    end

    -- Add PTF header at start to signal TextBoxWidget to interpret PTF markers
    return PTF_HEADER .. restore_code(result)
end

return stripMarkdown
