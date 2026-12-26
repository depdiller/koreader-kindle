--[[--
Displays some text in a scrollable view.

@usage
    local chatgptviewer = ChatGPTViewer:new{
        title = _("I can scroll!"),
        text = _("I'll need to be longer than this example to scroll."),
    }
    UIManager:show(chatgptviewer)
]]
local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local ButtonDialog = require("ui/widget/buttondialog")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local CheckButton = require("ui/widget/checkbutton")
local Device = require("device")
local logger = require("logger")
local Geom = require("ui/geometry")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local MovableContainer = require("ui/widget/container/movablecontainer")
local Notification = require("ui/widget/notification")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local ScrollHtmlWidget = require("ui/widget/scrollhtmlwidget")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local TextViewer = require("ui/widget/textviewer")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local T = require("ffi/util").template
local util = require("util")
local _ = require("koassistant_gettext")
local Screen = Device.screen
local MD = require("apps/filemanager/lib/md")
local SpinWidget = require("ui/widget/spinwidget")
local UIConstants = require("koassistant_ui.constants")
local ActionGrid = require("koassistant_ui.action_grid")
local ActionMenu = require("koassistant_ui.action_menu")
local RequestScroll = require("koassistant_ui.request_scroll")
local Languages = require("koassistant_languages")

-- Strip markdown syntax for text mode (preserves readability without formatting)
-- Used when render_markdown is false - converts markdown to plain text with visual hints
-- Uses universal symbols that work for ALL scripts (Arabic, CJK, etc.)
-- Uses PTF (Poor Text Formatting) for bold text - TextBoxWidget renders these as actual bold
local function protectMarkdownCode(text, format_code)
    local prefix = "KOASSISTANTCODEPLACEHOLDER"
    while text:find(prefix, 1, true) do prefix = prefix .. "X" end
    local snippets = {}
    local function protect(code, fence)
        local marker = prefix .. (#snippets + 1) .. prefix
        local replacement, markup = format_code(code, fence, marker)
        snippets[#snippets + 1] = replacement
        return markup or marker
    end
    text = text:gsub("(```[^\n]*\n)(.-)\n?[ \t]*```", function(fence, code)
        return protect(code, fence)
    end)
    text = text:gsub("`([^`\n]+)`", function(code) return protect(code) end)
    return text, function(processed)
        return (processed:gsub(prefix .. "(%d+)" .. prefix, function(index)
            return snippets[tonumber(index)]
        end))
    end
end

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

-- Fix BiDi issues in dictionary RTL compact view
-- In RTL paragraphs, LTR content displays left-to-right internally, so the
-- last element of an LTR sequence sits at the right edge (read first in RTL).
-- For Latin headwords followed by IPA, this puts IPA rightmost (wrong).
-- Fix: swap IPA before headword in logical order so headword ends up rightmost.
local function fixIPABidi(text)
    if not text then return text end
    local LRM = "\226\128\142"            -- U+200E Left-to-Right Mark
    local PTF_BOLD_START = "\239\191\178" -- U+FFF2 in UTF-8
    local PTF_BOLD_END = "\239\191\179"   -- U+FFF3 in UTF-8
    -- For Latin headwords: swap IPA before headword in logical order
    -- so headword appears rightmost (read first) in RTL paragraph
    text = text:gsub(
        PTF_BOLD_START .. "(.-)" .. PTF_BOLD_END .. " (/[^/\n]+/)",
        function(bold_content, ipa)
            if bold_content:match("[a-zA-Z]") then
                return ipa .. " " .. PTF_BOLD_START .. bold_content .. PTF_BOLD_END
            end
            return PTF_BOLD_START .. bold_content .. PTF_BOLD_END .. " " .. ipa
        end
    )
    -- Wrap IPA in LRM to anchor slashes correctly (don't touch surrounding spaces)
    text = text:gsub("(/[^/\n]+/)", LRM .. "%1" .. LRM)
    return text
end

-- UTF-8 pattern for Arabic script detection (U+0600-U+06FF = bytes 216-219)
local RTL_PATTERN = "[\216-\219][\128-\191]"
local LATIN_PATTERN = "[a-zA-Z]"

-- Check if text has dominant RTL content (for general chat auto-detection)
-- Returns true only if RTL characters outnumber Latin characters
-- This prevents switching for English text that merely references e.g. Arabic
-- Optional sample_size limits scanning to first N characters (for large content)
local function hasDominantRTL(text, sample_size)
    if not text or text == "" then return false end
    local check_text = sample_size and text:sub(1, sample_size) or text
    local rtl_count = 0
    for _ in check_text:gmatch(RTL_PATTERN) do
        rtl_count = rtl_count + 1
    end
    if rtl_count == 0 then return false end
    local latin_count = 0
    for _ in check_text:gmatch(LATIN_PATTERN) do
        latin_count = latin_count + 1
    end
    return rtl_count > latin_count
end

-- Get the latest assistant response from message history (excludes user input/context)
local function getLatestResponse(message_history)
    if not message_history or not message_history.messages then return "" end
    -- Iterate backwards to find the last assistant message
    for i = #message_history.messages, 1, -1 do
        local msg = message_history.messages[i]
        if msg.role == "assistant" and msg.content then
            return msg.content
        end
    end
    return ""
end

-- Post-process HTML for RTL support in markdown view
-- Uses inline CSS text-align since MuPDF doesn't support dir attribute
local function addHtmlBidiAttributes(html, options)
    if not html then return html end
    options = options or {}
    -- When true, use startsWithRTL for paragraphs (for RTL dictionary language)
    local use_starts_with_rtl = options.use_starts_with_rtl or false

    -- Normalize HTML: collapse whitespace between tags for easier pattern matching
    local normalized = html:gsub(">%s+<", "><")

    local rtl_pattern = "[\216-\219][\128-\191]"
    local latin_pattern = "[a-zA-Z]"

    -- Unicode directional marks for BiDi control
    local RLM = "\226\128\143"  -- U+200F Right-to-Left Mark
    local RLI = "\226\129\167"  -- U+2067 Right-to-Left Isolate
    local PDI = "\226\129\169"  -- U+2069 Pop Directional Isolate

    -- Strip HTML tags to get text content for language detection
    local function stripTags(s)
        return s:gsub("<[^>]+>", "")
    end

    -- Check if text is pure RTL (has RTL, no Latin)
    local function isPureRTL(s)
        local text = stripTags(s)
        return text:match(rtl_pattern) and not text:match(latin_pattern)
    end

    -- Check if text starts with RTL (for bullet list handling)
    local function startsWithRTL(s)
        local text = stripTags(s):gsub("^%s+", "")  -- Strip tags and leading whitespace
        return text:match("^" .. rtl_pattern) ~= nil
    end

    -- Apply BiDi formatting to pure RTL content
    local function formatRTLContent(content, addStyle)
        -- Add RLM before trailing period for correct visual placement
        local fixed = content:gsub("%.(%s*)$", RLM .. ".%1")
        -- Also handle period before closing tags
        fixed = fixed:gsub("(%.)(%s*</[^>]+>%s*)$", RLM .. "%1%2")
        if addStyle then
            return string.format('<p style="text-align: right;">%s%s</p>', RLM, fixed)
        else
            return RLM .. fixed
        end
    end

    -- Convert ordered lists to paragraphs with per-item RTL detection
    -- MuPDF doesn't support RTL list markers, so we convert to paragraphs
    -- Uses Western numerals consistently (matches text view behavior)
    normalized = normalized:gsub("<ol>(.-)</ol>", function(list_content)
        local items = {}
        local num = 1
        for item_content in list_content:gmatch("<li>(.-)</li>") do
            local item_text = stripTags(item_content)
            local item_has_rtl = item_text:match(rtl_pattern)
            local item_has_latin = item_text:match(latin_pattern)

            if item_has_rtl and not item_has_latin then
                -- Pure RTL item → RLM establishes RTL base direction, number goes on right
                table.insert(items, string.format(
                    '<p style="text-align: right;">%s%d. %s</p>',
                    RLM, num, item_content
                ))
            else
                -- LTR or mixed item → number on left
                table.insert(items, string.format('<p>%d. %s</p>', num, item_content))
            end
            num = num + 1
        end
        return table.concat(items, "")
    end)

    -- Convert unordered lists to paragraphs with per-item RTL detection
    -- For bullets: RTL if text STARTS with RTL (matches text view behavior)
    normalized = normalized:gsub("<ul>(.-)</ul>", function(list_content)
        local items = {}
        for item_content in list_content:gmatch("<li>(.-)</li>") do
            if startsWithRTL(item_content) then
                -- Starts with RTL → use BiDi isolate to maintain proper content ordering
                -- RLI isolates the content in RTL context, bullet outside isolate goes to visual right
                table.insert(items, string.format(
                    '<p style="text-align: right;">%s• %s%s</p>',
                    RLI, item_content, PDI
                ))
            else
                -- Starts with LTR → bullet on left
                table.insert(items, string.format('<p>• %s</p>', item_content))
            end
        end
        return table.concat(items, "")
    end)

    -- Continue processing with normalized HTML
    html = normalized

    -- Process block-level elements: li, h1-h6 (paragraphs handled earlier)
    -- Pattern captures: opening tag, content, closing tag
    local function processBidiElement(tag_open, content, tag_close)
        if isPureRTL(content) then
            -- Pure RTL content → apply BiDi formatting
            local fixed = formatRTLContent(content, false)  -- false = don't wrap in <p>
            return tag_open:gsub(">$", ' style="text-align: right;">') .. fixed .. tag_close
        else
            -- LTR or mixed content → leave as-is (default left alignment works)
            return tag_open .. content .. tag_close
        end
    end

    -- Handle "fake" bullet lists: paragraphs with • at start of lines (AI often generates these)
    -- Also apply BiDi formatting to ALL paragraphs here (including non-bullet)
    html = html:gsub("<p>(.-)</p>", function(content)
        -- Check if this looks like a bullet list (multiple lines starting with •)
        if content:match("\n") and content:match("^•") then
            local items = {}
            for line in content:gmatch("[^\n]+") do
                if line:match("^•") then
                    -- Remove leading bullet and space
                    local item_text = line:gsub("^•%s*", "")
                    if item_text ~= "" then
                        -- For bullets: RTL if text STARTS with RTL (matches text view)
                        if startsWithRTL(item_text) then
                            -- Use BiDi isolate for proper content ordering
                            table.insert(items, string.format(
                                '<p style="text-align: right;">%s• %s%s</p>',
                                RLI, item_text, PDI
                            ))
                        else
                            -- Starts with LTR → bullet on left
                            table.insert(items, string.format('<p>• %s</p>', item_text))
                        end
                    end
                else
                    -- Non-bullet line - apply BiDi formatting based on RTL detection mode
                    if line ~= "" then
                        local line_is_rtl = use_starts_with_rtl and startsWithRTL(line) or isPureRTL(line)
                        if line_is_rtl then
                            table.insert(items, formatRTLContent(line, true))
                        else
                            table.insert(items, "<p>" .. line .. "</p>")
                        end
                    end
                end
            end
            return table.concat(items, "")
        end
        -- Not a bullet list - apply BiDi formatting based on RTL detection mode
        -- use_starts_with_rtl: for dictionary popup with RTL language, align if STARTS with RTL
        -- default: only align if PURE RTL (no Latin characters)
        local is_rtl = use_starts_with_rtl and startsWithRTL(content) or isPureRTL(content)
        if is_rtl then
            return formatRTLContent(content, true)
        end
        return "<p>" .. content .. "</p>"
    end)

    -- Note: Paragraphs are now fully handled above (bullet and non-bullet)
    -- No additional paragraph processing needed

    -- Process list items (for remaining non-RTL lists)
    html = html:gsub("(<li>)(.-)(</li>)", processBidiElement)

    -- Process headers h1-h6
    for i = 1, 6 do
        local open_tag = "<h" .. i .. ">"
        local close_tag = "</h" .. i .. ">"
        html = html:gsub("(" .. open_tag .. ")(.-)" .. close_tag, function(tag_open, content)
            return processBidiElement(tag_open, content, close_tag)
        end)
    end

    return html
end

-- Show link options dialog
-- Delegates to KOReader's ReaderLink when available (gets all registered plugin
-- buttons like Wallabag, Wikipedia, etc.), falls back to basic dialog otherwise.
local link_dialog  -- Forward declaration for closures
local function showLinkDialog(link_url)
    if not link_url then return end

    -- When a book is open, delegate to ReaderLink's external link dialog.
    -- This gives us all registered plugin buttons (Wallabag, Wikipedia, etc.)
    local ReaderUI = require("apps/reader/readerui")
    local reader_ui = ReaderUI.instance
    if reader_ui and reader_ui.link then
        reader_ui.link:onGoToExternalLink(link_url)
        return
    end

    -- Fallback: basic dialog when no book is open (file browser, general chat)
    local QRMessage = require("ui/widget/qrmessage")

    local buttons = {}

    table.insert(buttons, {
        {
            text = _("Copy"),
            callback = function()
                Device.input.setClipboardText(link_url)
                UIManager:close(link_dialog)
                UIManager:show(Notification:new{
                    text = _("Link copied to clipboard"),
                })
            end,
        },
        {
            text = _("Show QR code"),
            callback = function()
                UIManager:close(link_dialog)
                UIManager:show(QRMessage:new{
                    text = link_url,
                    width = Screen:getWidth(),
                    height = Screen:getHeight(),
                })
            end,
        },
    })

    -- Add Wallabag if the plugin is loaded (works from file browser too)
    local row2 = {}
    local FileManager = require("apps/filemanager/filemanager")
    local fm = FileManager.instance
    if fm and fm.wallabag then
        local Event = require("ui/event")
        table.insert(row2, {
            text = _("Add to Wallabag"),
            callback = function()
                UIManager:close(link_dialog)
                UIManager:broadcastEvent(Event:new("AddWallabagArticle", link_url))
            end,
        })
    end

    if Device:canOpenLink() then
        table.insert(row2, {
            text = _("Open in browser"),
            callback = function()
                UIManager:close(link_dialog)
                Device:openLink(link_url)
            end,
        })
    end

    if #row2 > 0 then
        table.insert(buttons, row2)
    end

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(link_dialog)
            end,
        },
    })

    link_dialog = ButtonDialog:new{
        title = T(_("External link:\n\n%1"), BD.url(link_url)),
        buttons = buttons,
    }
    UIManager:show(link_dialog)
end

-- Handle link taps in HTML content
local function handleLinkTap(link)
    if link and link.uri then
        showLinkDialog(link.uri)
    end
end

local function showChoiceDialog(title, buttons, max_width)
    local dialog
    for _, button in ipairs(buttons) do
        local choose = button.callback
        button.callback = function()
            UIManager:close(dialog)
            choose()
        end
    end
    local rows, width = ActionGrid.layout(buttons, max_width)
    rows[#rows + 1] = {{
        text = _("Cancel"),
        height = ActionGrid.buttonHeight(),
        font_bold = false,
        callback = function() UIManager:close(dialog) end,
    }}
    dialog = ButtonDialog:new{
        title = title,
        title_align = "center",
        width = math.min(max_width, math.max(width, Screen:scaleBySize(230))),
        buttons = rows,
    }
    UIManager:show(dialog)
    return dialog
end

-- Show the content picker for the "Ask every time" mode.
local function showContentPicker(viewer, trigger, title, is_translate, callback, parent)
    local options = {
        { value = "full", label = _("Chat + Info") },
        { value = "qa", label = _("Q & A") },
        { value = "response", label = is_translate and _("Translation only") or _("Reply only") },
        { value = "everything", label = _("All (debug)") },
    }
    local buttons = {}
    for _, opt in ipairs(options) do
        buttons[#buttons + 1] = {
            text = opt.label,
            callback = function() callback(opt.value) end,
        }
    end
    viewer:showShortMenu(trigger, title, buttons, false, parent)
end

-- Pre-process markdown tables to HTML (luamd doesn't support tables)
local function preprocessMarkdownTables(text)
    if not text then return text end

    local lines = {}
    for line in text:gmatch("([^\n]*)\n?") do
        table.insert(lines, line)
    end

    local result = {}
    local i = 1

    while i <= #lines do
        local line = lines[i]

        -- Check if this line looks like a table row (contains | and isn't a code block)
        local is_table_row = line:match("^%s*|.*|%s*$") or line:match("^%s*[^|]+|[^|]+")

        -- Also check if next line is a separator row (|----|----| pattern)
        local next_line = lines[i + 1]
        local is_separator = next_line and next_line:match("^%s*|?[%s%-:]+|[%s%-:|]+$")

        if is_table_row and is_separator then
            -- Found a markdown table, parse it
            local table_html = {"<table>"}

            -- Parse header row
            local header_cells = {}
            for cell in line:gmatch("[^|]+") do
                local trimmed = cell:match("^%s*(.-)%s*$")
                if trimmed and trimmed ~= "" then
                    table.insert(header_cells, trimmed)
                end
            end

            -- Parse alignment from separator row
            local alignments = {}
            for sep in next_line:gmatch("[^|]+") do
                local trimmed = sep:match("^%s*(.-)%s*$")
                if trimmed and trimmed:match("^:?%-+:?$") then
                    if trimmed:match("^:.*:$") then
                        table.insert(alignments, "center")
                    elseif trimmed:match(":$") then
                        table.insert(alignments, "right")
                    else
                        table.insert(alignments, "left")
                    end
                end
            end

            -- Generate header HTML
            table.insert(table_html, "<thead><tr>")
            for j, cell in ipairs(header_cells) do
                local align = alignments[j] or "left"
                table.insert(table_html, string.format('<th style="text-align:%s">%s</th>', align, cell))
            end
            table.insert(table_html, "</tr></thead>")

            -- Skip header and separator rows
            i = i + 2

            -- Parse body rows
            table.insert(table_html, "<tbody>")
            while i <= #lines do
                local body_line = lines[i]

                -- Check if still a table row
                if not (body_line:match("^%s*|.*|%s*$") or body_line:match("^%s*[^|]+|[^|]+")) then
                    break
                end

                -- Skip empty lines within table
                if body_line:match("^%s*$") then
                    break
                end

                local body_cells = {}
                for cell in body_line:gmatch("[^|]+") do
                    local trimmed = cell:match("^%s*(.-)%s*$")
                    if trimmed then
                        table.insert(body_cells, trimmed)
                    end
                end

                -- Generate row HTML
                table.insert(table_html, "<tr>")
                for j, cell in ipairs(body_cells) do
                    local align = alignments[j] or "left"
                    -- Skip empty cells that are just whitespace from leading/trailing |
                    if cell ~= "" then
                        table.insert(table_html, string.format('<td style="text-align:%s">%s</td>', align, cell))
                    end
                end
                table.insert(table_html, "</tr>")

                i = i + 1
            end
            table.insert(table_html, "</tbody></table>")

            table.insert(result, table.concat(table_html, "\n"))
        else
            table.insert(result, line)
            i = i + 1
        end
    end

    return table.concat(result, "\n")
end

-- Auto-linkify plain URLs that aren't already part of markdown links
-- Converts https://example.com to [https://example.com](https://example.com)
-- Also handles www.example.com (adds https://)
local function autoLinkUrls(text)
    if not text then return text end

    -- Step 1: Protect existing markdown links by storing them
    local links = {}
    local link_count = 0
    local result = text:gsub("%[([^%]]+)%]%(([^%)]+)%)", function(link_text, url)
        link_count = link_count + 1
        local placeholder = "XURLLINKX" .. link_count .. "XURLLINKX"
        links[link_count] = "[" .. link_text .. "](" .. url .. ")"
        return placeholder
    end)

    -- Step 2: Convert http:// and https:// URLs to markdown links
    result = result:gsub("(https?://[%w%-%./_~:?#@!$&'*+,;=%%]+)", function(url)
        -- Clean trailing punctuation
        local clean_url = url:gsub("[.,;:!?)]+$", "")
        local trailing = url:sub(#clean_url + 1)
        return "[" .. clean_url .. "](" .. clean_url .. ")" .. trailing
    end)

    -- Step 3: Convert www. URLs (need to check they're not already converted)
    -- Only match www. that isn't preceded by :// (to avoid matching https://www.)
    result = result:gsub("([^/])(www%.[%w%-%./_~:?#@!$&'*+,;=%%]+)", function(prefix, url)
        local clean_url = url:gsub("[.,;:!?)]+$", "")
        local trailing = url:sub(#clean_url + 1)
        return prefix .. "[" .. clean_url .. "](https://" .. clean_url .. ")" .. trailing
    end)
    -- Handle www. at very start of text
    if result:match("^www%.") then
        result = result:gsub("^(www%.[%w%-%./_~:?#@!$&'*+,;=%%]+)", function(url)
            local clean_url = url:gsub("[.,;:!?)]+$", "")
            local trailing = url:sub(#clean_url + 1)
            return "[" .. clean_url .. "](https://" .. clean_url .. ")" .. trailing
        end)
    end

    -- Step 4: Restore the protected markdown links
    for i = 1, link_count do
        local placeholder = "XURLLINKX" .. i .. "XURLLINKX"
        result = result:gsub(placeholder, function() return links[i] end)
    end

    return result
end

-- Pre-process brackets to prevent them being rendered as links
-- Square brackets in markdown can be interpreted as link references
local function preprocessBrackets(text)
    if not text then return text end

    -- Strategy: Preserve real markdown links [text](url) but escape other brackets
    -- Real links have the pattern: [text](url) where url starts with http/https/mailto/# or is a relative path

    -- First, temporarily replace real markdown links with placeholders
    local links = {}
    local link_count = 0

    -- Match [text](url) pattern - url can be http, https, mailto, #anchor, or relative path
    local protected_text = text:gsub("%[([^%]]+)%]%(([^%)]+)%)", function(link_text, url)
        link_count = link_count + 1
        local placeholder = "XMDLINKX" .. link_count .. "XMDLINKX"
        links[link_count] = "[" .. link_text .. "](" .. url .. ")"
        return placeholder
    end)

    -- Now escape all remaining square brackets to HTML entities
    protected_text = protected_text:gsub("%[", "&#91;")
    protected_text = protected_text:gsub("%]", "&#93;")

    -- Restore the real links from placeholders
    for i = 1, link_count do
        local placeholder = "XMDLINKX" .. i .. "XMDLINKX"
        protected_text = protected_text:gsub(placeholder, function() return links[i] end)
    end

    return protected_text
end

local function renderMarkdown(text)
    local protected, restore_code = protectMarkdownCode(text or "", function(code, fence, marker)
        local escaped = code:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
        return escaped, fence and ("~~~" .. marker .. "~~~") or ("`" .. marker .. "`")
    end)
    local preprocessed = preprocessMarkdownTables(preprocessBrackets(autoLinkUrls(protected)))
    -- luamd emits code bodies as raw HTML. Restore escaped, unmodified code only
    -- after parsing, with block boundaries and indentation left to the HTML widget.
    preprocessed = preprocessed:gsub("~~~(KOASSISTANTCODEPLACEHOLDERX*%d+KOASSISTANTCODEPLACEHOLDERX*)~~~",
        "```\n%1\n```")
    local html, err = MD(preprocessed, {})
    return html and restore_code(html), err
end

-- CSS for markdown rendering (function to support dynamic text-align)
local function getViewerCSS(text_align)
    text_align = text_align or "justify"
    return string.format([[
@page {
    margin: 0;
    font-family: 'Noto Sans';
}

body {
    margin: 0;
    line-height: 1.3;
    text-align: %s;
    padding: 0;
}

blockquote {
    margin: 0.5em 0;
    padding-left: 1em;
    border-left: 3px solid #ccc;
}

code {
    background-color: #f0f0f0;
    padding: 0.1em 0.3em;
    border-radius: 3px;
    font-family: monospace;
    font-size: 0.9em;
}

pre {
    background-color: #f0f0f0;
    padding: 0.5em;
    border-radius: 3px;
    overflow-x: auto;
    margin: 0.5em 0;
}

pre code {
    background-color: transparent;
    padding: 0;
}

ol, ul {
    margin: 0.5em 0;
    padding-left: 1.5em;
}

h1, h2, h3, h4, h5, h6 {
    margin: 0.5em 0 0.3em 0;
    font-weight: bold;
}

h1 { font-size: 1.5em; }
h2 { font-size: 1.3em; }
h3 { font-size: 1.1em; }

p {
    margin: 0.5em 0;
}

table {
    border-collapse: collapse;
    margin: 0.5em 0;
}

td, th {
    border: 1px solid #ccc;
    padding: 0.3em 0.5em;
}

th {
    background-color: #f0f0f0;
    font-weight: bold;
}

hr {
    border: none;
    border-top: 1px solid #999;
    margin: 0.8em 0;
}
]], text_align)
end

local ChatGPTViewer = InputContainer:extend {
  title = nil,
  text = nil,
  width = nil,
  height = nil,
  buttons_table = nil,
  -- See TextBoxWidget for details about these options
  -- We default to justified and auto_para_direction to adapt
  -- to any kind of text we are given (book descriptions,
  -- bookmarks' text, translation results...).
  -- When used to display more technical text (HTML, CSS,
  -- application logs...), it's best to reset them to false.
  alignment = "left",
  justified = true,
  render_markdown = true, -- Convert markdown to HTML for display
  strip_markdown_in_text_mode = true, -- Strip markdown syntax in plain text mode
  markdown_font_size = 20, -- Font size for markdown rendering
  text_align = "justify", -- Text alignment for markdown: "justify" or "left"
  lang = nil,
  para_direction_rtl = nil,
  auto_para_direction = true,
  alignment_strict = false,

  title_face = Font:getFace("smallinfofont"), -- Regular weight (default x_smalltfont is Bold)
  title_multilines = nil,         -- see TitleBar for details
  title_shrink_font_to_fit = nil, -- see TitleBar for details
  text_face = Font:getFace("x_smallinfofont"),
  fgcolor = Blitbuffer.COLOR_BLACK,
  text_padding = Size.padding.large,
  text_margin = Size.margin.small,
  button_padding = Size.padding.default,
  -- Bottom row with Close, Find buttons. Also added when no caller's buttons defined.
  add_default_buttons = nil,
  default_hold_callback = nil,   -- on each default button
  find_centered_lines_count = 5, -- line with find results to be not far from the center

  onAskQuestion = nil,
  save_callback = nil, -- New callback for saving chat
  export_callback = nil, -- New callback for exporting chat
  tag_callback = nil, -- Callback for tagging chat (receives showTagDialog function)
  pin_callback = nil, -- Callback for pinning/unpinning response as artifact
  star_callback = nil, -- Callback for starring/unstarring conversation
  get_pin_state = nil, -- Function returning (is_pinned, pin_id)
  get_star_state = nil, -- Function returning is_starred
  scroll_to_bottom = false, -- Whether to scroll to bottom on show
  scroll_to_last_question = false, -- Whether to scroll to last user question on show

  -- Recreate function for rotation handling
  -- Set by dialogs.lua to enable window recreation on screen rotation
  _recreate_func = nil,

  -- Session-only toggle for hiding highlighted text (does not persist)

  -- Session-only web search override (nil = follow global, true = force on, false = force off)
  session_web_search_override = nil,

  -- Compact view mode (used for dictionary lookups)
  compact_view = false,

  -- Dictionary view mode (full-size with dictionary buttons)
  dictionary_view = false,

  -- Minimal buttons mode (used for dictionary lookups)
  -- Frequent commands and a menu for the rest
  minimal_buttons = false,

  -- Translate view mode (special view for translations)
  -- Shows: MD/Text, Copy, Expand, Toggle Quote, Close
  translate_view = false,

  -- Session toggle for hiding original text in translate view
  translate_hide_quote = false,

  -- Original highlighted text for translate view toggle
  original_highlighted_text = nil,

  -- Simple view mode (read-only viewer for cached analyses)
  -- Shows only: MD/Text, Copy, Scroll, Close (plus Regenerate/Delete if callbacks provided)
  simple_view = false,

  -- Callbacks for simple_view regenerate/delete functionality
  -- on_regenerate: function() called when user clicks Regenerate (should close viewer and regenerate)
  -- on_delete: function() called when user clicks Delete (should close viewer and clear cache)
  -- cache_type_name: display name for confirmation dialogs (e.g., "X-Ray", "Summary", "Analysis")
  on_regenerate = nil,
  regenerate_label = nil,  -- Custom label for regenerate button (e.g., "Update" instead of "Regenerate")
  on_delete = nil,
  cache_type_name = nil,

  -- Artifact viewer context (simple_view only)
  -- _info_text: pre-built multi-line string for Info popup (model, date, source, etc.)
  -- _artifact_file: book file path for cross-navigation and Open button
  -- _artifact_key: current artifact key for excluding from "Other Artifacts" list
  -- _artifact_book_title/author: for passing to cross-navigation viewers
  -- _book_open: whether the book is currently open in the reader
  _info_text = nil,
  _artifact_file = nil,
  _artifact_key = nil,
  _artifact_book_title = nil,
  _artifact_book_author = nil,
  _book_open = false,

  -- Callbacks for notebook viewer (simple_view for notebooks)
  -- on_edit: function() called when user clicks Edit (should close viewer and open editor)
  -- on_open_reader: function() called when user clicks Open in Reader (should close viewer and open ReaderUI)
  -- on_export: function() called when user clicks Export (for non-cache content like notebooks)
  on_edit = nil,
  on_open_reader = nil,
  on_export = nil,

  -- Metadata for cache export (simple_view only)
  -- Contains: cache_type, book_title, book_author, progress_decimal, model, timestamp, used_annotations
  cache_metadata = nil,

  -- Original cache content without metadata header (simple_view only)
  -- Used by copy/export to avoid duplicating metadata already added by Export.formatCacheContent()
  _cache_content = nil,

  -- Selection position data for "Save to Note" feature
  -- Contains pos0, pos1, sboxes, pboxes for recreating highlight
  selection_data = nil,

  -- Configuration passed from dialogs.lua (must be in defaults to ensure proper option merging)
  configuration = nil,
}

function ChatGPTViewer:showOwnedMenu(menu, trigger, options, parent)
  local owner = parent or self
  local on_close = menu.onCloseWidget
  menu.onCloseWidget = function(dialog)
    if self._actions_menu == dialog then self._actions_menu = parent end
    if on_close then on_close(dialog) end
  end
  ActionMenu.show(owner, menu, trigger, options)
  self._actions_menu = menu
end

function ChatGPTViewer:showActionsMenu(trigger, actions, menu_width, title, prefer_down, parent, rows_per_page, titlebar)
  if type(trigger) == "string" then
    trigger = self.button_table:getButtonById(trigger).dimen
  end
  local frame = self.frame.dimen
  local gap = Size.margin.default
  local menu
  local rows = {}
  for i, action_row in ipairs(actions) do
    rows[i] = {}
    for j, action in ipairs(action_row) do
      rows[i][j] = {
        id = action.id,
        text = action.text_func and action.text_func() or action.text,
        height = ActionGrid.buttonHeight(),
        align = action.align,
        width = action.width,
        font_bold = false,
        enabled = action.enabled,
        enabled_func = action.enabled_func,
        hold_callback = action.hold_callback,
        allow_hold_when_disabled = action.allow_hold_when_disabled,
        callback = function()
          local button = action.id and menu:getButtonById(action.id)
          local anchor = button and button.dimen:copy()
          if action.opens_submenu or action.keeps_menu_open then
            action.callback(anchor, menu)
          else
            ActionMenu.close(self)
            action.callback(anchor)
          end
        end,
      }
    end
  end
  menu = ButtonDialog:new{
    title = title,
    title_align = "left",
    width = math.min(menu_width, frame.w - 2 * gap),
    buttons = rows,
    rows_per_page = rows_per_page or not trigger and 6 or nil,
  }
  function menu:onCloseWidget()
    UIManager:setDirty(nil, function() return "ui", self.movable.dimen end)
  end
  local protected = {}
  if trigger and not parent then
    -- Keep the complete row of title-bar or toolbar controls visible.
    protected[1] = { x = frame.x, y = trigger.y, w = frame.w, h = trigger.h }
  end
  if parent then protected[#protected + 1] = parent:getContentSize() end
  self:showOwnedMenu(menu, trigger, {
    prefer_down = prefer_down,
    titlebar = titlebar,
    parents = protected,
    frames = parent and { frame },
  }, parent)
end

local function shortMenuLayout(title, buttons)
  local rows = {}
  local border = 2 * (Size.border.window + Size.padding.button + Size.margin.default)
  local heading = TextWidget:new{ text = title, face = ButtonDialog.info_face }
  local title_width = heading:getSize().w
      + 2 * (Size.border.window + Size.padding.button + ButtonDialog.info_padding + ButtonDialog.info_margin)
  heading:free()
  local width = math.max(Screen:scaleBySize(180), title_width)
  for _, button in ipairs(buttons) do
    local item = {}
    for key, value in pairs(button) do item[key] = value end
    item.align = "left"
    width = math.max(width, ActionGrid.labelWidth(item.text, false, item.align) + border)
    rows[#rows + 1] = { item }
  end
  return rows, width
end

function ChatGPTViewer:showShortMenu(trigger, title, buttons, prefer_down, parent, rows_per_page)
  local rows, width = shortMenuLayout(title, buttons)
  self:showActionsMenu(trigger, rows, width, title, prefer_down, parent, rows_per_page)
end

function ChatGPTViewer:showAdaptiveSubmenu(trigger, title, buttons, parent, rows_per_page)
  local frame = self.frame.dimen
  local layout = package.loaded.kindle_action_layout
  local rows, width = shortMenuLayout(title, buttons)
  if layout then
    local box = parent:getContentSize()
    local side_width = math.max(box.x - frame.x, frame.x + frame.w - box.x - box.w)
    if side_width < width + 2 * layout.frameClearance() then
      local max_width = math.min(frame.w - 2 * layout.frameClearance(), Screen:scaleBySize(440))
      rows, width = ActionGrid.layout(buttons, max_width)
    end
  end
  self:showActionsMenu(trigger, rows, width, title, false, parent, rows_per_page)
end

function ChatGPTViewer:isDefinitionView()
  return self.minimal_buttons or self.compact_view or self.dictionary_view
end

function ChatGPTViewer:getVocabularyWord()
  return self._vocabulary_entry and self._vocabulary_entry.word or self.original_highlighted_text
end

function ChatGPTViewer:getVocabularyCards()
  local notes = package.loaded.vocab_notes
  local word = self:getVocabularyWord()
  if not notes or not word or word == "" then return {} end
  local cards, err = notes.getCards(word)
  if not cards then
    logger.warn("KOAssistant: failed to read Vocabulary state", err)
  end
  return cards or {}
end

function ChatGPTViewer:openVocabularyCards()
  local notes = package.loaded.vocab_notes
  local word = self:getVocabularyWord()
  if not notes or not word or #self:getVocabularyCards() == 0 then return end
  local ReaderUI = require("apps/reader/readerui")
  if not notes.openCard(word, ReaderUI.instance or self._ui, self) then
    UIManager:show(Notification:new{ text = _("Unable to open Vocabulary card."), timeout = 2 })
  end
end

function ChatGPTViewer:refreshVocabularyAction()
  self._vocabulary_card_count = #self:getVocabularyCards()
  if not self.translate_view then return end
  local button = self.button_table and self.button_table:getButtonById("vocab_add")
  local label = self._vocabulary_card_count > 0 and _("View card") or _("Add to Vocabulary")
  if button and button.text ~= label then
    button:setText(label, button.width)
    UIManager:setDirty(self, "ui", button.dimen)
  end
end

function ChatGPTViewer:getVocabularyAction()
  local word = self:getVocabularyWord()
  local response = getLatestResponse(self._message_history or self.original_history)
  self._vocabulary_card_count = #self:getVocabularyCards()
  local view_translation = self.translate_view and self._vocabulary_card_count > 0
  local add_label, view_label = _("Add to Vocabulary"), _("View card")
  return {
    text = view_translation and view_label or add_label,
    min_width = math.max(ActionGrid.labelWidth(add_label), ActionGrid.labelWidth(view_label)),
    id = "vocab_add",
    enabled = not not (package.loaded.vocab_notes and word and word ~= ""
      and (view_translation or response:find("%S"))),
    callback = function()
      if self.translate_view and #self:getVocabularyCards() > 0 then
        self:openVocabularyCards()
      else
        self:activateVocabularyCard()
      end
    end,
    hold_callback = function() self:openVocabularyCards() end,
  }
end

function ChatGPTViewer:getTranslateToolbar()
  local buttons = { {
    icon = "hl.copy",
    id = "copy_chat",
    callback = function()
      local chat_history = self._message_history or self.original_history
      if not chat_history then
        UIManager:show(Notification:new{
          text = _("No translation to copy"),
          timeout = 2,
        })
        return
      end

      local features = self.configuration and self.configuration.features or {}
      local content = features.translate_copy_content or "response"
      if content == "global" then
        content = features.copy_content or "full"
      end
      local style = features.export_style or "markdown"

      local function doCopy(selected_content)
        local Export = require("koassistant_export")
        local book_metadata = features.book_metadata
        local books_info = features.is_multi_book_context and features.books_info or nil
        local data = Export.fromHistory(chat_history, self.original_highlighted_text, book_metadata, books_info)
        local text = Export.format(data, selected_content, style)

        Device.input.setClipboardText(text)
        UIManager:show(Notification:new{
          text = _("Copied"),
          timeout = 2,
        })
      end

      if content == "ask" then
        showContentPicker(self, "copy_chat", _("Copy Content"), true, doCopy)
      else
        doCopy(content)
      end
    end,
    hold_callback = function()
      UIManager:show(Notification:new{ text = _("Copy"), timeout = 2 })
    end,
  } }

  if self:hasBookNoteAnchor() then
    buttons[#buttons + 1] = {
      icon = "hl.note",
      id = "save_to_note",
      callback = function() self:saveToNote() end,
      hold_callback = function()
        UIManager:show(Notification:new{ text = _("Save to Note"), timeout = 2 })
      end,
    }
  end
  local vocabulary = self:getVocabularyAction()
  if vocabulary.enabled then
    buttons[#buttons + 1] = vocabulary
  end
  for _, button in ipairs(buttons) do
    button.height = ActionGrid.buttonHeight()
  end
  return buttons
end

function ChatGPTViewer:getTranslationLanguageAction()
  local config = self.configuration
  if not config._rerun_action then return end
  local plugin = config._rerun_plugin
  local languages = plugin and plugin.getCombinedLanguages and plugin:getCombinedLanguages() or {}
  local current = config.features.translation_language
  local choices, seen = {}, {}
  for _i, language in ipairs(languages) do
    if language ~= current and not seen[language] then
      seen[language] = true
      choices[#choices + 1] = {
        text = T(_("Translate to %1"), Languages.getDisplay(language)),
        callback = function()
          self:rerunAction(nil, function(request)
            request.translation_language = language
            request.translation_use_primary = false
          end)
        end,
      }
    end
  end
  local action = ActionGrid.actionOrMenu(choices, {
    text = _("Translate to…"),
    opens_submenu = true,
    callback = function(anchor, parent)
      self:showAdaptiveSubmenu(anchor, _("Translate to"), choices, parent, 3)
    end,
  })
  if action then action.id = "change_language" end
  return action
end

function ChatGPTViewer:activateVocabularyCard()
  local notes = package.loaded.vocab_notes
  local word = self:getVocabularyWord()
  if not notes or not word or word == "" then return end
  local response = getLatestResponse(self._message_history or self.original_history)
  if not response:find("%S") then return end
  local entry = {}
  for key, value in pairs(self._vocabulary_entry or {}) do entry[key] = value end
  entry.word = word
  entry.note = response
  entry.definition_kind = self.translate_view and "ai_translation" or "ai"
  entry.definition_word = self.original_highlighted_text
  local save = package.loaded.vocab_selection
  if save then
    local ReaderUI = require("apps/reader/readerui")
    save(word, response, ReaderUI.instance or self._ui, nil, {
      entry = entry, owner = self, on_saved = function() self:refreshVocabularyAction() end,
      success_message = T(_("Added '%1' to vocabulary"), word),
    })
    return
  end
  local ok, detail = notes.saveDefinition(entry)
  local message
  if ok then
    self:refreshVocabularyAction()
    message = T(_("Added '%1' to vocabulary"), word)
  elseif detail == "missing_source" then
    message = _("Select text in a book to save its source.")
  else
    logger.warn("KOAssistant: failed to add vocabulary word", detail)
    message = _("Error adding to vocabulary.")
  end
  UIManager:show(Notification:new{ text = message, timeout = 2 })
end

function ChatGPTViewer:getResponseLanguage()
  local features = self.configuration.features or {}
  if self:isDefinitionView() then return features.dictionary_language end
  return features.response_language
end

function ChatGPTViewer:getResponseLanguageLabel()
  local language = self:getResponseLanguage()
  if language and language ~= "" then return Languages.getDisplay(language) end
  return self:isDefinitionView() and _("Follow lookup") or _("Follow input")
end

function ChatGPTViewer:rerunAction(action, update_features)
  local config = self.configuration
  local current_action = config._rerun_action
  action = action or current_action
  local switching = action ~= current_action
  local base = config._rerun_config or config
  local request = {}
  for key, value in pairs(base) do
    if type(key) ~= "string" or not key:match("^_rerun_") then request[key] = value end
  end
  local features = {}
  for key, value in pairs(base.features or {}) do features[key] = value end
  request.features = features
  if switching then
    features.compact_view = nil
    features.dictionary_view = nil
    features.minimal_buttons = nil
    features.translate_view = nil
    features.translate_hide_quote = nil
    features.is_full_page_translate = nil
  end
  local displayed = config.features or {}
  features._original_context = displayed._original_context
  features._original_context_mode = displayed._original_context_mode
  if update_features then update_features(features) end
  local Dialogs = require("koassistant_dialogs")
  Dialogs.executeDirectAction(config._rerun_ui, action, self.original_highlighted_text, request, config._rerun_plugin, self)
end

function ChatGPTViewer:showResponseLanguage()
  if self._reply_pending then return end
  local config = self.configuration
  local action = config._rerun_action
  local regenerate = action and self.title ~= _("Chat")
  local definition = self:isDefinitionView()
  local plugin = config._rerun_plugin or self._plugin
  local features = config.features or {}
  local langs = plugin and plugin.getCombinedLanguages and plugin:getCombinedLanguages()
      or features.interaction_languages or {}
  if #langs == 0 then
    local SystemPrompts = require("prompts/system_prompts")
    local primary = SystemPrompts.parseUserLanguages(features.interaction_languages or features.user_languages,
      features.primary_language)
    langs = { primary }
  end
  local current = self:getResponseLanguage()
  if current == "" then current = nil end
  local buttons, seen = {}, {}
  local selected_index

  local function addLanguage(id, label, language)
    local selected = current == language
    if selected then selected_index = #buttons + 1 end
    buttons[#buttons + 1] = {
      id = id,
      text = (selected and "✓  " or "") .. label,
      callback = function()
        if selected then return end
        local question
        if language then
          question = T(regenerate and _("Regenerate in %1?") or _("Use %1 for the next reply?"), label)
        elseif regenerate then
          question = definition and _("Regenerate in the language of the lookup?")
              or _("Regenerate in the language of the question or selection?")
        else
          question = _("Follow the language of your question or selection?")
        end
        local ConfirmBox = require("ui/widget/confirmbox")
        self:showOwnedMenu(ConfirmBox:new{
          text = question,
          ok_text = regenerate and _("Regenerate") or _("Use"),
          ok_callback = function()
            if not regenerate then
              config.features = features
              features.response_language = language
              if not self._show_sent_book_text then
                self._titlebar:setSubTitle(self:getResponseLanguageLabel())
              end
              return
            end
            local key = definition and "dictionary_language" or "response_language"
            self:rerunAction(action, function(request) request[key] = language end)
          end,
        })
      end,
    }
  end

  addLanguage("language_auto", definition and _("Follow lookup language") or _("Follow question or selection"))
  local function addExplicitLanguage(language)
    if not seen[language] then
      addLanguage("language_" .. language, Languages.getDisplay(language), language)
      seen[language] = true
    end
  end
  for _, language in ipairs(langs) do addExplicitLanguage(language) end
  if current then addExplicitLanguage(current) end

  local title = regenerate and _("Answer language") or _("Language for next reply")
  local quick_choices = buttons
  if #buttons > 5 then
    quick_choices = { buttons[1], buttons[2], buttons[3], buttons[4] }
    if selected_index and selected_index > 4 then quick_choices[4] = buttons[selected_index] end
    local more_choices = {}
    local shown = {}
    for _, button in ipairs(quick_choices) do shown[button] = true end
    for _, button in ipairs(buttons) do
      if not shown[button] then more_choices[#more_choices + 1] = button end
    end
    quick_choices[5] = {
      id = "more_languages",
      text = _("More languages…"),
      opens_submenu = true,
      callback = function(anchor, parent)
        self:showAdaptiveSubmenu(anchor, _("More languages"), more_choices, parent, 3)
      end,
    }
  end
  self:showShortMenu(self._titlebar.left_button.dimen, title, quick_choices, true)
end

local function splitNearbySelection(selection, nearby)
  if not selection or selection == "" or not nearby then return end
  -- The delimiters belong to the prompt. Format them only in the reader-facing copy.
  local first, last = nearby:find(">>>" .. selection .. "<<<", 1, true)
  if first then return nearby:sub(1, first - 1), nearby:sub(last + 1) end
end

local function hasNearbyText(selection, nearby)
  if not nearby or util.trim(nearby) == "" then return false end
  local before, after = splitNearbySelection(selection, nearby)
  if before then return util.trim(before .. after) ~= "" end
  return util.trim(nearby) ~= util.trim(selection or "")
end

ChatGPTViewer.hasNearbyText = hasNearbyText

local nearby_defaults = { explain = "explain", quick_define = "definition" }

function ChatGPTViewer.nearbyDefaultKey(action)
  return action and nearby_defaults[action.id]
end

function ChatGPTViewer.setRequestNearby(features, nearby, enabled)
  local mode = features._original_context_mode or features.dictionary_context_mode
  features._original_context = nearby
  features.dictionary_context_mode = enabled and (mode and mode ~= "none" and mode or "sentence") or "none"
  features.dictionary_context = enabled and nearby or ""
end

function ChatGPTViewer:isExplainResult()
  local action = self.configuration._rerun_action
  return action and action.id == "explain" and self.title ~= _("Chat")
end

local function markPassage(selection)
  local quote = package.loaded.kindle_quote_style
  return quote and quote.mark(selection) or "【" .. selection .. "】"
end

local function newPassagePreview(quote, text, width)
  if quote then return quote.preview(text, width, 2) end
  local face = Font:getFace("smallinfofont")
  return TextBoxWidget:new{
    text = text,
    face = face,
    width = width,
    height = 2 * math.floor(1.3 * face.size + 0.5),
    height_adjust = true,
    height_overflow_show_ellipsis = true,
    auto_para_direction = true,
  }
end

local function getPassagePreview(quote, selection, nearby, width, button_space)
  local before, after = splitNearbySelection(selection, nearby)
  local text = util.trim((before and before .. markPassage(selection) .. after or selection):gsub("%s+", " "))
  -- Older requests can carry a separate excerpt without selection markers.
  local attached = not before and hasNearbyText(selection, nearby)
  local preview = newPassagePreview(quote, text, attached and width - button_space or width)
  if not preview.line_with_ellipsis then return preview, attached end

  preview:free()
  if before then
    -- Keep the selection on screen even when the saved prefix spans many lines.
    local chars = util.splitToChars(before:gsub("%s+", " "))
    before = table.concat(chars, "", math.max(1, #chars - 31))
    if #chars > 32 then before = before:gsub("^%S+%s+", "", 1) end
    text = util.trim((before .. markPassage(selection) .. after):gsub("%s+", " "))
  end
  return newPassagePreview(quote, text, width - button_space), true
end

function ChatGPTViewer:init()
  -- Use passed configuration, or load from disk as fallback
  if not self.configuration then
    self.configuration = {}
    local ok, loaded_config = pcall(dofile, require("datastorage"):getSettingsDir() .. "/koassistant.koplugin/configuration.lua")
    if ok and loaded_config then
      self.configuration = loaded_config
    end
  end

  local features = self.configuration.features
  if features then
    self.compact_view = self.compact_view or features.compact_view
    self.dictionary_view = self.dictionary_view or features.dictionary_view
  end

  -- calculate window dimension using shared constants
  -- Uses Wikipedia-style dimensions: near-100% with tiny margin
  self.align = "center"
  self.region = Geom:new {
    x = 0, y = 0,
    w = Screen:getWidth(),
    h = Screen:getHeight(),
  }
  self.width = self.width or UIConstants.CHAT_WIDTH()

  -- Height calculation depends on view mode:
  -- - compact_view: fixed compact height (60%)
  -- - translate_view: dynamic height based on content, capped at max
  -- - standard: full Wikipedia-style height
  if self.compact_view then
    self.height = self.height or UIConstants.COMPACT_DIALOG_HEIGHT()
  elseif self.dictionary_view then
    self.height = self.height or UIConstants.CHAT_HEIGHT()
  elseif self.simple_view or self.translate_view or (self.configuration and self.configuration.features and self.configuration.features.translate_view) then
    -- Dynamic height for simple/translate view (like Wikipedia)
    -- Calculate based on content length, capped at max available height
    self.height = self.height or self:calculateDynamicHeight()
  else
    self.height = self.height or UIConstants.CHAT_HEIGHT()
  end

  self._find_next = false
  self._find_next_button = false
  self._old_virtual_line_num = 1

  if Device:hasKeys() then
    self.key_events.Close = { { Device.input.group.Back } }
  end

  if Device:isTouchDevice() then
    local range = Geom:new {
      x = 0, y = 0,
      w = Screen:getWidth(),
      h = Screen:getHeight(),
    }
    self.ges_events = {
      TapClose = {
        GestureRange:new {
          ges = "tap",
          range = range,
        },
      },
      Swipe = {
        GestureRange:new {
          ges = "swipe",
          range = range,
        },
      },
      MultiSwipe = {
        GestureRange:new {
          ges = "multiswipe",
          range = range,
        },
      },
      -- Allow selection of one or more words (see textboxwidget.lua):
      HoldStartText = {
        GestureRange:new {
          ges = "hold",
          range = range,
        },
      },
      HoldPanText = {
        GestureRange:new {
          ges = "hold_pan",
          range = range,
          rate = Screen.low_pan_rate and 5.0 or 30.0,
        },
      },
      HoldReleaseText = {
        GestureRange:new {
          ges = "hold_release",
          range = range,
        },
        -- callback function when HoldReleaseText is handled as args
        args = function(text, hold_duration, start_idx, end_idx, to_source_index_func)
          self:handleTextSelection(text, hold_duration, start_idx, end_idx, to_source_index_func)
        end
      },
      -- These will be forwarded to MovableContainer after some checks
      ForwardingTouch = { GestureRange:new { ges = "touch", range = range, }, },
      ForwardingPan = { GestureRange:new { ges = "pan", range = range, }, },
      ForwardingPanRelease = { GestureRange:new { ges = "pan_release", range = range, }, },
    }
  end

  local action = self.configuration._rerun_action
  local features = self.configuration.features or {}
  self._language_control = (action or self.title == _("Chat"))
      and not (self.translate_view or features.translate_view or self.simple_view)
  local explain = self:isExplainResult()
  local definition_result = action and action.id == "quick_define"
      and (self:isDefinitionView() or features.minimal_buttons)
  local reading_result = explain or definition_result
  local selection = self.original_highlighted_text
  local display_title = self.title
  if reading_result and selection and selection ~= "" then
    display_title = T(_("%1 · %2"), self.title, util.trim(selection:gsub("%s+", " ")))
  end
  local history = self._message_history or self.original_history
  local sources = history and history:getBookSourceKinds() or {}
  for _, source in ipairs(self.sent_book_sources or {}) do sources[source.kind] = true end
  self._show_sent_book_text = next(sources) ~= nil
  if self._show_sent_book_text and Device:hasKeys() and not Device:isTouchDevice() then
    self.key_events.ShowSentBookText = { { "Menu" } }
  end
  local subtitle = self._language_control and self:getResponseLanguageLabel()
  if self._show_sent_book_text then
    if sources.book or sources.summary or sources.highlights or sources.annotations then
      subtitle = _("Book text sent")
    elseif sources.page then
      subtitle = _("Sent: page text")
    elseif sources.selection then
      subtitle = sources.nearby and _("Sent: selected and nearby text") or _("Sent: selected text only")
    else
      subtitle = _("Sent: nearby text")
    end
    if Device:isTouchDevice() then subtitle = subtitle .. "  ›" end
  end
  if self.sent_book_sources and not self._show_sent_book_text then
    subtitle = _("No book text sent")
  end
  local sent_text_touch = self._show_sent_book_text and Device:isTouchDevice()
  local status_padding
  if sent_text_touch then
    -- Give the three header actions separate touch targets without shifting the icons.
    local icon_width = Screen:scaleBySize(G_defaults:readSetting("DGENERIC_ICON_SIZE") * TitleBar.left_icon_size_ratio)
    status_padding = math.max(TitleBar.title_h_padding, ActionGrid.target() - icon_width - TitleBar.button_padding)
  end
  local titlebar = TitleBar:new {
    width = self.width,
    title_h_padding = status_padding,
    align = "left",
    with_bottom_line = true,
    title = display_title,
    title_face = self.title_face,
    title_multilines = not reading_result and self.title_multilines,
    title_shrink_font_to_fit = not reading_result and self.title_shrink_font_to_fit,
    close_callback = function() self:onClose() end,
    show_parent = self,
    subtitle = subtitle or nil,
    left_icon = "appbar.settings",
    left_icon_tap_callback = function()
      if self._language_control then
        self:showResponseLanguage()
      else
        self:showViewerSettings()
      end
    end,
  }
  if self._language_control or sent_text_touch then
    local button = titlebar.left_button
    if self._language_control then
      local source = debug.getinfo(1, "S").source:sub(2)
      local directory = source:match("^(.*[/])") or ""
      button.image:free()
      button.image.file = directory .. "resources/globe.svg"
    end
    local spare = math.max(0, titlebar:getHeight() - button.height)
    button.padding_top = math.floor(spare / 2)
    button.padding_bottom = spare - button.padding_top
    if sent_text_touch then
      button.padding_right = math.max(status_padding, ActionGrid.target() - button.width - button.padding_left)
      button.horizontal_group:resetLayout()
    end
    button:update()
    button.button:resetLayout()

    local close = titlebar.right_button
    local extra_height = ActionGrid.target() - close:getSize().h
    if sent_text_touch then
      close.padding_left = math.max(status_padding, ActionGrid.target() - close.width - close.padding_right)
      close.horizontal_group:resetLayout()
    end
    if extra_height > 0 or sent_text_touch then
      close.padding_bottom = close.padding_bottom + math.max(0, extra_height)
      close:update()
      close.button:resetLayout()
    end
  end
  self._titlebar = titlebar

  -- Scroll buttons stay always enabled - simpler and more reliable than
  -- tracking state across widget recreation (MD/Text mode toggle).
  -- No-op callback kept for compatibility with ScrollTextWidget.
  self._buttons_scroll_callback = function() end

  local chat_toolbar = {
    {
      text = self.title == _("Explain") and _("Reply in Chat…") or _("Reply…"),
      id = "ask_another_question",
      font_bold = true,
      callback = function()
        self:askAnotherQuestion()
      end,
    },
    {
      text_func = function()
        -- Show "Autosaved" when auto-save is active for this chat:
        -- auto_save_all_chats, OR auto_save_chats + already saved once
        local features = self.configuration and self.configuration.features
        local auto_save = features and (
          features.auto_save_all_chats or
          (features.auto_save_chats ~= false and features.chat_saved)
        )
        local skip_save = features and features.storage_key == "__SKIP__"
        local expanded_from_skip = features and features.expanded_from_skip
        return (auto_save and not skip_save and not expanded_from_skip) and _("Autosaved") or _("Save")
      end,
      id = "save_chat",
      callback = function()
        if self.save_callback then
          self.save_callback(self)
        else
          local Notification = require("ui/widget/notification")
          UIManager:show(Notification:new{
            text = _("Save function not available"),
            timeout = 2,
          })
        end
      end,
      hold_callback = self.default_hold_callback,
    },
    {
      icon = "hl.copy",
      id = "copy_chat",
      enabled = Device:hasClipboard(),
      callback = function()
        local history = self._message_history or self.original_history
        if not history then
          UIManager:show(Notification:new{
            text = _("No chat to copy"),
            timeout = 2,
          })
          return
        end

        local features = self.configuration and self.configuration.features or {}
        local content = features.copy_content or "full"
        local style = features.export_style or "markdown"
        if self._language_control then
          self:copyResponse()
          return
        end

        -- Helper to perform the copy
        local function doCopy(selected_content)
          local Export = require("koassistant_export")
          -- Extract book metadata and books_info from configuration
          local book_metadata = features.book_metadata
          local books_info = features.is_multi_book_context and features.books_info or nil
          local data = Export.fromHistory(history, self.original_highlighted_text, book_metadata, books_info)
          local text = Export.format(data, selected_content, style)

          Device.input.setClipboardText(text)
          UIManager:show(Notification:new{
            text = _("Copied"),
            timeout = 2,
          })
        end

        if content == "ask" then
          showContentPicker(self, "copy_chat", _("Copy Content"), false, doCopy)
        else
          doCopy(content)
        end
      end,
      hold_callback = function()
        UIManager:show(Notification:new{ text = _("Copy"), timeout = 2 })
      end,
    },
  }
  -- Session override > global setting
  local function getWebSearchState()
    if self.session_web_search_override ~= nil then
      return self.session_web_search_override
    end
    -- Check global setting from configuration
    local cfg = self.configuration
    if cfg and cfg.features and cfg.features.enable_web_search then
      return true
    end
    return false
  end
  local notebook_action = self:getNotebookAction()
  notebook_action.enabled = notebook_action.enabled and not self._language_control
  local chat_actions = {
    {{
      text = _("Book note"),
      id = "save_to_note",
      enabled = not self._language_control and self.selection_data ~= nil,
      opens_submenu = true,
      callback = function(anchor, parent)
        self:saveToNote(anchor, parent)
      end,
      hold_callback = function()
        UIManager:show(Notification:new{
          text = _("Save response as note on highlighted text"),
          timeout = 2,
        })
      end,
    }, notebook_action},
    {{
      text = _("Tags"),
      id = "tag_chat",
      callback = function()
        if self.tag_callback then
          self.tag_callback(self)
        else
          UIManager:show(Notification:new{
            text = _("Tag function not available"),
            timeout = 2,
          })
        end
      end,
      hold_callback = function()
        UIManager:show(Notification:new{
          text = _("Add or manage tags for this chat"),
          timeout = 2,
        })
      end,
    }, {
      text = _("Pin") .. " / " .. _("Star"),
      id = "pin_star",
      opens_submenu = true,
      callback = function(anchor, parent)
        self:showPinStarDialog(anchor, parent)
      end,
    }},
    {{
      text = _("Export"),
      id = "export_chat",
      opens_submenu = true,
      callback = function(anchor, parent)
        self:showExportDialog(anchor, parent)
      end,
      hold_callback = function()
        UIManager:show(Notification:new{
          text = _("Save chat to file"),
          timeout = 2,
        })
      end,
    }, {
      text_func = function()
        return self.render_markdown and _("View as plain text") or _("View formatted")
      end,
      id = "toggle_markdown",
      callback = function()
        self:toggleMarkdown()
      end,
      hold_callback = function()
        UIManager:show(Notification:new{
          text = _("Toggle between markdown and plain text display"),
          timeout = 2,
        })
      end,
    }},
    {{
      text_func = function()
        return _("Web Search") .. " · " .. (getWebSearchState() and _("ON") or _("OFF"))
      end,
      id = "toggle_web_search",
      callback = function()
        self.session_web_search_override = not getWebSearchState()
      end,
      hold_callback = function()
        UIManager:show(Notification:new{
          text = _("Toggle web search for this session (Anthropic, Gemini)"),
          timeout = 2,
        })
      end,
    }, {
      text_func = function()
        return self.hide_highlighted_text and _("Show Quote") or _("Hide Quote")
      end,
      id = "toggle_highlight",
      enabled_func = function()
        -- Only enable when there's highlighted text to show/hide
        return self.original_highlighted_text and self.original_highlighted_text ~= ""
          and not self.configuration.features._assistant_passage_preview
      end,
      callback = function()
        self:toggleHighlightVisibility()
      end,
      hold_callback = function()
        UIManager:show(Notification:new{
          text = _("Toggle highlighted text display in chat"),
          timeout = 2,
        })
      end,
    }},
    {{
      text = _("Top"),
      id = "top",
      callback = function()
        if self.render_markdown then
          local htmlbox = self.scroll_text_w.htmlbox_widget
          if htmlbox then
            -- Already at top - do nothing to avoid unnecessary refresh
            if htmlbox.page_number == 1 then
              return
            end
            -- Use scrollToRatio for smooth scroll without full re-render
            self.scroll_text_w:scrollToRatio(0)
          end
        else
          self.scroll_text_w:scrollToTop()
        end
      end,
      hold_callback = self.default_hold_callback,
      allow_hold_when_disabled = true,
    }, {
      text = _("Bottom"),
      id = "bottom",
      callback = function()
        if self.render_markdown then
          -- If rendering in a ScrollHtmlWidget, use scrollToRatio
          self.scroll_text_w:scrollToRatio(1)
        else
          self.scroll_text_w:scrollToBottom()
        end
      end,
      hold_callback = self.default_hold_callback,
      allow_hold_when_disabled = true,
    }},
  }
  local navigation = explain and table.remove(chat_actions)
  if navigation then
    for i, button in ipairs(navigation) do
      local label = i == 1 and _("Go to beginning") or _("Go to end")
      button.text = i == 1 and "⇱" or "⇲"
      button.enabled = false
      button.hold_callback = function()
        UIManager:show(Notification:new{ text = label, timeout = 2 })
      end
    end
  end
  if self._language_control then
    table.remove(chat_actions, 1)
    local settings = {{
      text = _("View settings…"),
      id = "view_settings",
      opens_submenu = true,
      callback = function(anchor, parent) self:showViewerSettings(anchor, parent) end,
    }}
    if explain then
      settings[#settings + 1] = self:getRegenerateAction()
    elseif not self._show_sent_book_text then
      settings[#settings + 1] = {
        text = _("Request options…"),
        id = "request_options",
        enabled = selection and selection ~= "",
        callback = function() self:showAttachedPassage() end,
      }
    end
    if self._show_sent_book_text and not Device:isTouchDevice() then
      settings[#settings + 1] = self:getSentBookTextAction()
    end
    table.insert(chat_actions, 1, settings)
  end
  chat_toolbar[4] = {
    text = _("More…"),
    id = "chat_actions",
    callback = function()
      local max_width = math.min(self.frame.dimen.w - 2 * Size.margin.default, Screen:scaleBySize(440))
      if not self._language_control then
        self:showActionsMenu("chat_actions", chat_actions, math.min(max_width, Screen:scaleBySize(356)))
        return
      end
      local actions = {}
      for _, row in ipairs(chat_actions) do
        for _, item in ipairs(row) do
          item.text = item.text_func and item.text_func() or item.text
          actions[#actions + 1] = item
        end
      end
      local rows, width = ActionGrid.layout(actions, max_width)
      self:showActionsMenu("chat_actions", rows, width)
    end,
  }
  chat_toolbar[5] = {
    text = _("Close"),
    id = "close",
    callback = function()
      self:onClose()
    end,
    hold_callback = self.default_hold_callback,
  }

  -- Use configuration setting if present, otherwise use instance setting
  if self._display_override ~= nil then
    self.render_markdown = self._display_override
  elseif self.configuration.features and self.configuration.features.render_markdown ~= nil then
    self.render_markdown = self.configuration.features.render_markdown
  end
  if self.configuration.features and self.configuration.features.strip_markdown_in_text_mode ~= nil then
    self.strip_markdown_in_text_mode = self.configuration.features.strip_markdown_in_text_mode
  end
  if self.configuration.features and self.configuration.features.markdown_font_size then
    self.markdown_font_size = self.configuration.features.markdown_font_size
  end
  if self.configuration.features and self.configuration.features.text_align then
    self.text_align = self.configuration.features.text_align
  end
  if self.configuration.features and self.configuration.features.show_debug_in_chat ~= nil then
    self.show_debug_in_chat = self.configuration.features.show_debug_in_chat
  end

  -- Initialize hide_highlighted_text based on settings and text length
  -- This determines initial button state (Show Quote vs Hide Quote)
  -- Must happen BEFORE button table creation so text_func sees correct value
  -- Simple view has its own info header that should always be visible (no quote toggle)
  if self.configuration.features then
    if self.hide_highlighted_text == nil and not self.simple_view then
      local highlight_text = self.original_highlighted_text or ""
      local threshold = self.configuration.features.long_highlight_threshold or 280
      self.hide_highlighted_text = self.configuration.features.hide_highlighted_text or
        (self.configuration.features.hide_long_highlights and string.len(highlight_text) > threshold)
    end
    if self.configuration.features.minimal_buttons then
      self.minimal_buttons = true
    end
    if self.configuration.features.translate_view then
      self.translate_view = true
    end
    if self.configuration.features.translate_hide_quote then
      self.translate_hide_quote = true
    end
    -- Dictionary view: text mode and RTL settings (applies to both compact and full dictionary)
    if self.compact_view or self.dictionary_view then
      -- Check if text mode is forced for all dictionary lookups
      if self.configuration.features.dictionary_text_mode then
        self.render_markdown = false
      end
      -- Set RTL paragraph direction when dictionary language is RTL
      local dict_lang = self.configuration.features.dictionary_language
      if Languages.isRTL(dict_lang) then
        self.para_direction_rtl = true
        self.auto_para_direction = false  -- Override auto-detection with explicit RTL
        -- Default to text mode for RTL dictionary if setting enabled (and not already forced)
        if not self.configuration.features.dictionary_text_mode and
           self.configuration.features.rtl_dictionary_text_mode ~= false then
          self.render_markdown = false
        end
      end
    end
    -- Translate view: RTL text mode setting
    if self.translate_view then
      local trans_lang = self.configuration.features.translation_language
      if Languages.isRTL(trans_lang) then
        self.para_direction_rtl = true
        self.auto_para_direction = false  -- Override auto-detection with explicit RTL
        -- Default to text mode for RTL translation if setting enabled
        if self.configuration.features.rtl_translate_text_mode ~= false then
          self.render_markdown = false
        end
      end
    end
    -- Standard chat view: auto-detect RTL in AI response if setting enabled
    -- (compact_view and translate_view have their own RTL handling via language settings)
    if not self.compact_view and not self.dictionary_view and not self.translate_view and not self.simple_view then
      if self.configuration.features.rtl_chat_text_mode ~= false then
        local latest_response = getLatestResponse(self._message_history or self.original_history)
        if hasDominantRTL(latest_response) then
          self.para_direction_rtl = true
          self.auto_para_direction = false
          self.render_markdown = false
        end
      end
    end
    -- Simple view (caches/summaries): auto-detect RTL in content
    -- Uses sampling (first 10KB) for performance on large cached content
    if self.simple_view and self.text then
      if self.configuration.features.rtl_chat_text_mode ~= false then
        if hasDominantRTL(self.text, 10000) then
          self.para_direction_rtl = true
          self.auto_para_direction = false
          self.render_markdown = false
        end
      end
    end
  end

  -- Compact dictionary toolbar and optional actions
  local dictionary_actions = {}
  local dictionary_buttons = {}

  table.insert(dictionary_actions, {
    text_func = function()
      return self.render_markdown and _("View as plain text") or _("View formatted")
    end,
    id = "toggle_markdown",
    enabled = true,
    callback = function()
      self:toggleMarkdown()
    end,
    hold_callback = function()
      UIManager:show(Notification:new{
        text = _("Toggle between markdown and plain text display"),
        timeout = 2,
      })
    end,
  })

  table.insert(dictionary_buttons, {
    icon = "hl.copy",
    id = "copy_chat",
    callback = function()
      local chat_history = self._message_history or self.original_history
      if not chat_history then
        UIManager:show(Notification:new{
          text = _("No response to copy"),
          timeout = 2,
        })
        return
      end

      local features = self.configuration and self.configuration.features or {}
      local content = features.dictionary_copy_content or "response"
      if content == "global" then
        content = features.copy_content or "full"
      end
      local style = features.export_style or "markdown"
      if self._language_control then
        self:copyResponse()
        return
      end

      -- Helper to perform the copy
      local function doCopy(selected_content)
        local Export = require("koassistant_export")
        local book_metadata = features.book_metadata
        local books_info = features.is_multi_book_context and features.books_info or nil
        local data = Export.fromHistory(chat_history, self.original_highlighted_text, book_metadata, books_info)
        local text = Export.format(data, selected_content, style)

        Device.input.setClipboardText(text)
        UIManager:show(Notification:new{
          text = _("Copied"),
          timeout = 2,
        })
      end

      if content == "ask" then
        showContentPicker(self, "copy_chat", _("Copy Content"), false, doCopy)
      else
        doCopy(content)
      end
    end,
    hold_callback = function()
      UIManager:show(Notification:new{ text = _("Copy"), timeout = 2 })
    end,
  })

  -- Save the AI response to the original book selection.
  table.insert(dictionary_actions, {
    text = _("Book note"),
    id = "save_to_note",
    enabled = not self._language_control and self.selection_data ~= nil,
    callback = function()
      self:saveToNote()
    end,
    hold_callback = function()
      UIManager:show(Notification:new{
        text = self.selection_data
          and _("Save AI response as note on highlighted word")
          or _("No selection data available (word position not captured)"),
        timeout = 2,
      })
    end,
  })

  -- Wikipedia lookup
  table.insert(dictionary_actions, {
    text = _("Wikipedia"),
    enabled = self.original_highlighted_text ~= nil and self.original_highlighted_text ~= "",
    id = "lookup_wikipedia",
    callback = function()
      local word = self.original_highlighted_text
      if word and word ~= "" then
        local ReaderUI = require("apps/reader/readerui")
        local reader_ui = ReaderUI.instance
        if reader_ui and reader_ui.wikipedia then
          reader_ui.wikipedia:onLookupWikipedia(word, true, nil, false, nil)
        else
          UIManager:show(Notification:new{
            text = _("Wikipedia not available"),
            timeout = 2,
          })
        end
      else
        UIManager:show(Notification:new{
          text = _("No word to look up"),
          timeout = 2,
        })
      end
    end,
    hold_callback = function()
      UIManager:show(Notification:new{
        text = _("Look up word in Wikipedia"),
        timeout = 2,
      })
    end,
  })

  if self:isDefinitionView() then
    table.insert(dictionary_buttons, self:getVocabularyAction())
  end

  if self.compact_view then
    table.insert(dictionary_actions, {
      text = _("Expand"),
      id = "expand_view",
      enabled = true,
      callback = function() self:expandToDictionaryView() end,
    })
  end
  table.insert(dictionary_buttons, {
    text = _("Open in Chat"),
    id = "open_in_chat",
    font_bold = true,
    callback = function() self:expandToFullView() end,
  })

  local has_rerun = self.configuration._rerun_action
  table.insert(dictionary_actions, self:getRegenerateAction())
  if self._show_sent_book_text and not Device:isTouchDevice() then
    table.insert(dictionary_actions, self:getSentBookTextAction())
  end

  -- Action switcher (re-run with another dictionary action)
  -- Get current action and other dictionary popup actions
  local current_action = self.configuration and self.configuration._rerun_action
  local other_actions = {}
  if has_rerun and self.configuration._rerun_plugin then
    local action_service = self.configuration._rerun_plugin.action_service
    if action_service then
      local all_dict_actions = action_service:getDictionaryPopupActionObjects(true)
      for _i, action in ipairs(all_dict_actions) do
        if (not current_action or action.id ~= current_action.id)
            and not action.exclude_from_compact then
          table.insert(other_actions, action)
        end
      end
    end
  end

  table.insert(dictionary_actions, {
    text = #other_actions == 1 and require("action_service").getActionDisplayText(
        other_actions[1], self.configuration.features) or _("Switch action…"),
    id = "switch_action",
    enabled = has_rerun and #other_actions > 0,
    opens_submenu = #other_actions > 1,
    callback = function(anchor, parent)
      if not has_rerun or #other_actions == 0 then return end

      -- If only one other action, switch directly
      if #other_actions == 1 then
        self:rerunAction(other_actions[1])
        return
      end

      -- Show popup with other actions
      local action_buttons = {}
      for _i, action in ipairs(other_actions) do
        table.insert(action_buttons, {
          text = require("action_service").getActionDisplayText(action, self.configuration.features),
          callback = function()
            self:rerunAction(action)
          end,
        })
      end
      self:showShortMenu(anchor, _("Switch action"), action_buttons, false, parent)
    end,
    hold_callback = function()
      UIManager:show(Notification:new{
        text = #other_actions > 0
          and _("Switch to a different dictionary action")
          or _("No other dictionary actions available"),
        timeout = 2,
      })
    end,
  })

  -- Simple view buttons - read-only viewer for cached analyses
  -- Row 1: Copy, [Artifacts], Export, ⇱ (top), ⇲ (bottom)
  -- Row 2: MD/Text, Info, [Update/Regenerate/Open Doc], [Delete], Close
  -- Notebook mode replaces Row 2 middle with: Open in Reader, Edit
  local simple_view_row1 = {
    {
      text = _("Copy"),
      id = "copy_cache",
      callback = function()
        local copy_text
        if self.cache_metadata then
          -- Include metadata header like file export
          -- Use _cache_content (original text without info header) to avoid duplicating metadata
          local Export = require("koassistant_export")
          copy_text = Export.formatCacheContent(self._cache_content or self.text, self.cache_metadata, "markdown")
        else
          copy_text = self.text
        end
        Device.input.setClipboardText(copy_text)
        UIManager:show(Notification:new{
          text = _("Copied to clipboard"),
          timeout = 2,
        })
      end,
      hold_callback = self.default_hold_callback,
    },
  }

  -- Artifacts button (cross-navigate to other cached artifacts for the same book)
  if self._artifact_file then
    local ActionCache = require("koassistant_action_cache")
    local open_doc = self._plugin and self._plugin.ui and self._plugin.ui.document or nil
    local other_artifacts = ActionCache.getAvailableArtifactsWithPinned(self._artifact_file, self._artifact_key, open_doc)
    if #other_artifacts > 0 then
      table.insert(simple_view_row1, {
        text = _("Artifacts"),
        id = "artifacts",
        callback = function()
          local ButtonDialog = require("ui/widget/buttondialog")
          local art_buttons = {}
          for _idx, art in ipairs(other_artifacts) do
            local captured = art
            local label = captured.name
            table.insert(art_buttons, {{
              text = label,
              callback = function()
                if not (captured.is_section_group or captured.is_wiki_group or captured.is_pinned_group) then
                  UIManager:close(self._artifacts_dialog)
                end
                if captured.is_section_xray_group then
                  -- Show section X-Ray sub-popup without closing the viewer
                  local sec_buttons = {}
                  for _idx2, sec in ipairs(captured.data) do
                    if sec.key ~= captured._excluded_section_key then
                      local cap_sec = sec
                      local sec_label = cap_sec.label or cap_sec.key
                      local sec_doc = self._plugin and self._plugin.ui and self._plugin.ui.document
                      local page_info = cap_sec.data and ActionCache.reconvertPageSummary(cap_sec.data, sec_doc) or ""
                      local sec_display = page_info ~= "" and (sec_label .. " (" .. page_info .. ")") or sec_label
                      table.insert(sec_buttons, {{
                        text = sec_display,
                        callback = function()
                          UIManager:close(self._section_group_dialog)
                          UIManager:close(self._artifacts_dialog)
                          self:onClose()
                          if self._plugin then
                            self._plugin:showCacheViewer({
                              name = sec_label, key = cap_sec.key, data = cap_sec.data,
                              book_title = self._artifact_book_title,
                              book_author = self._artifact_book_author,
                              file = self._artifact_file })
                          end
                        end,
                      }})
                    end
                  end
                  if #sec_buttons > 0 then
                    self._section_group_dialog = ButtonDialog:new{
                      title = _("View Section X-Rays"),
                      buttons = sec_buttons,
                    }
                    UIManager:show(self._section_group_dialog)
                  end
                elseif captured.is_section_group then
                  -- Show generic section sub-popup without closing the viewer
                  local sec_buttons = {}
                  local type_label = ActionCache.SECTION_TYPE_LABELS
                      and ActionCache.SECTION_TYPE_LABELS[captured.section_type] or captured.section_type
                  for _idx2, sec in ipairs(captured.data) do
                    if sec.key ~= captured._excluded_section_key then
                      local cap_sec = sec
                      local sec_label = cap_sec.label or cap_sec.key
                      local sec_doc = self._plugin and self._plugin.ui and self._plugin.ui.document
                      local page_info = cap_sec.data and ActionCache.reconvertPageSummary(cap_sec.data, sec_doc) or ""
                      local sec_display = page_info ~= "" and (sec_label .. " (" .. page_info .. ")") or sec_label
                      table.insert(sec_buttons, {{
                        text = sec_display,
                        callback = function()
                          UIManager:close(self._section_group_dialog)
                          UIManager:close(self._artifacts_dialog)
                          self:onClose()
                          if self._plugin then
                            self._plugin:showCacheViewer({
                              name = T(_("Section %1: %2"), type_label, sec_label),
                              key = cap_sec.key, data = cap_sec.data,
                              book_title = self._artifact_book_title,
                              book_author = self._artifact_book_author,
                              file = self._artifact_file })
                          end
                        end,
                      }})
                    end
                  end
                  if #sec_buttons > 0 then
                    local group_title = ActionCache.SECTION_GROUP_NAMES
                        and ActionCache.SECTION_GROUP_NAMES[captured.section_type]
                        or (captured.section_type .. " sections")
                    self._section_group_dialog = ButtonDialog:new{
                      title = group_title,
                      buttons = sec_buttons,
                    }
                    UIManager:show(self._section_group_dialog)
                  end
                elseif captured.is_wiki_group then
                  -- Show wiki sub-popup; close parent viewer when opening a wiki entry
                  local wiki_buttons = {}
                  for _idx2, wiki in ipairs(captured.data) do
                    local cap_wiki = wiki
                    table.insert(wiki_buttons, {{
                      text = cap_wiki.label,
                      callback = function()
                        UIManager:close(self._wiki_group_dialog)
                        UIManager:close(self._artifacts_dialog)
                        self:onClose()
                        -- ChatGPTViewer already in scope (this IS the chatgptviewer module)
                        local viewer = ChatGPTViewer:new{
                          title = T(_("AI Wiki: %1"), cap_wiki.label),
                          text = cap_wiki.data.result,
                          sent_book_sources = cap_wiki.data.sent_book_sources,
                          simple_view = true,
                          cache_type_name = _("AI Wiki"),
                          on_delete = function()
                            local ac = require("koassistant_action_cache")
                            ac.clear(self._artifact_file, cap_wiki.key)
                            UIManager:show(Notification:new{
                              text = _("AI Wiki deleted"),
                              timeout = 2,
                            })
                          end,
                          _book_open = self._book_open,
                          _plugin = self._plugin,
                          _artifact_file = self._artifact_file,
                          _artifact_key = cap_wiki.key,
                          _artifact_book_title = self._artifact_book_title,
                          _artifact_book_author = self._artifact_book_author,
                        }
                        UIManager:show(viewer)
                      end,
                    }})
                  end
                  if #wiki_buttons > 0 then
                    self._wiki_group_dialog = ButtonDialog:new{
                      title = _("AI Wiki Entries"),
                      buttons = wiki_buttons,
                    }
                    UIManager:show(self._wiki_group_dialog)
                  end
                elseif captured.is_pinned_group then
                  -- Show pinned sub-popup (inline viewer, same pattern as wiki group)
                  local pin_buttons = {}
                  for _idx2, pin in ipairs(captured.data) do
                    local cap_pin = pin
                    local pin_label = cap_pin.name or cap_pin.action_text or _("Pinned")
                    table.insert(pin_buttons, {{
                      text = pin_label,
                      callback = function()
                        UIManager:close(self._pinned_group_dialog)
                        UIManager:close(self._artifacts_dialog)
                        self:onClose()
                        local display_name = cap_pin.name or cap_pin.action_text or _("Pinned")
                        local info_parts = {}
                        if cap_pin.action_text and cap_pin.action_text ~= "" then
                            table.insert(info_parts, _("Action") .. ": " .. cap_pin.action_text)
                        end
                        if cap_pin.model and cap_pin.model ~= "" then
                            table.insert(info_parts, _("Model") .. ": " .. cap_pin.model)
                        end
                        if cap_pin.timestamp and cap_pin.timestamp > 0 then
                            table.insert(info_parts, _("Pinned") .. ": " .. os.date("%B %d, %Y", cap_pin.timestamp))
                        end
                        if cap_pin.user_prompt and cap_pin.user_prompt ~= "" then
                            local preview = cap_pin.user_prompt:sub(1, 200)
                            if #cap_pin.user_prompt > 200 then preview = preview .. "..." end
                            table.insert(info_parts, _("Prompt") .. ": " .. preview)
                        end
                        local PinnedManager = require("koassistant_pinned_manager")
                        local viewer = ChatGPTViewer:new{
                            title = display_name .. " (" .. _("Pinned") .. ")",
                            text = cap_pin.result or "",
                            simple_view = true,
                            cache_type_name = _("pinned artifact"),
                            cache_metadata = {
                                cache_type = "pinned",
                                book_title = cap_pin.book_title,
                                book_author = cap_pin.book_author,
                                model = cap_pin.model,
                                timestamp = cap_pin.timestamp,
                            },
                            _info_text = #info_parts > 0 and table.concat(info_parts, "\n") or nil,
                            on_delete = function()
                                PinnedManager.removePin(self._artifact_file, cap_pin.id)
                                UIManager:show(Notification:new{
                                    text = _("Pinned artifact removed"),
                                    timeout = 2,
                                })
                            end,
                            _book_open = self._book_open,
                            _plugin = self._plugin,
                            _artifact_file = self._artifact_file,
                            _artifact_key = "pinned:" .. (cap_pin.id or ""),
                            _artifact_book_title = self._artifact_book_title,
                            _artifact_book_author = self._artifact_book_author,
                        }
                        UIManager:show(viewer)
                      end,
                    }})
                  end
                  if #pin_buttons > 0 then
                    self._pinned_group_dialog = ButtonDialog:new{
                      title = _("Pinned Artifacts"),
                      buttons = pin_buttons,
                    }
                    UIManager:show(self._pinned_group_dialog)
                  end
                elseif self._plugin then
                  self:onClose()
                  if captured.is_per_action then
                    self._plugin:viewCachedAction(
                      { text = captured.name }, captured.key, captured.data,
                      { file = self._artifact_file, book_title = self._artifact_book_title,
                        book_author = self._artifact_book_author })
                  else
                    self._plugin:showCacheViewer({
                      name = captured.name, key = captured.key, data = captured.data,
                      book_title = self._artifact_book_title, book_author = self._artifact_book_author,
                      file = self._artifact_file })
                  end
                end
              end,
            }})
          end
          table.insert(art_buttons, {{
            text = _("Cancel"),
            callback = function() UIManager:close(self._artifacts_dialog) end,
          }})
          self._artifacts_dialog = ButtonDialog:new{
            title = _("Other Artifacts"),
            buttons = art_buttons,
          }
          UIManager:show(self._artifacts_dialog)
        end,
        hold_callback = self.default_hold_callback,
      })
    end
  end

  -- Export button (if cache_metadata or on_export callback is provided)
  if self.cache_metadata or self.on_export then
    table.insert(simple_view_row1, {
      text = _("Export"),
      id = "export_cache",
      callback = function()
        if self.on_export then
          self.on_export()
        else
          self:exportCacheContent()
        end
      end,
      hold_callback = self.default_hold_callback,
    })
  end

  -- Navigation buttons
  table.insert(simple_view_row1, {
    text = "⇱",
    id = "top",
    callback = function()
      if self.render_markdown then
        local htmlbox = self.scroll_text_w.htmlbox_widget
        if htmlbox then
          if htmlbox.page_number == 1 then
            return
          end
          self.scroll_text_w:scrollToRatio(0)
        end
      else
        self.scroll_text_w:scrollToTop()
      end
    end,
    hold_callback = self.default_hold_callback,
  })
  table.insert(simple_view_row1, {
    text = "⇲",
    id = "bottom",
    callback = function()
      if self.render_markdown then
        self.scroll_text_w:scrollToRatio(1)
      else
        self.scroll_text_w:scrollToBottom()
      end
    end,
    hold_callback = self.default_hold_callback,
  })

  -- Build second row based on whether callbacks are provided
  local simple_view_row2 = {}

  -- → Chat button: launch a new chat about this artifact
  if self.on_launch_chat then
    table.insert(simple_view_row2, {
      text = _("→ Chat"),
      id = "launch_chat",
      callback = function()
        local artifact_viewer = self
        local chat_input
        chat_input = InputDialog:new{
          title = _("Chat about this artifact"),
          input = "",
          input_type = "text",
          input_hint = _("What would you like to discuss?"),
          input_height = 8,
          allow_newline = true,
          input_multiline = true,
          text_height = 380,
          width = UIConstants.DIALOG_WIDTH(),
          text_widget_width = UIConstants.DIALOG_WIDTH() - Screen:scaleBySize(50),
          text_widget_height = math.floor(Screen:getHeight() * 0.38),
          buttons = {{
            {
              text = _("Cancel"),
              id = "close",
              font_bold = false,
              callback = function()
                UIManager:close(chat_input)
              end,
            },
            {
              text = _("Send"),
              is_enter_default = true,
              font_bold = false,
              callback = function()
                local input_text = chat_input:getInputText()
                UIManager:close(chat_input)
                if input_text and input_text ~= "" then
                  local launch_fn = artifact_viewer.on_launch_chat
                  artifact_viewer:onClose()
                  UIManager:scheduleIn(0.1, function()
                    launch_fn(input_text)
                  end)
                end
              end,
            },
          }},
        }
        -- Non-bold title
        chat_input.title_bar.title_face = Font:getFace("smallinfofont")
        chat_input.title_bar:init()
        -- Lighter input field border
        chat_input._input_widget._frame_textwidget.color = Blitbuffer.COLOR_GRAY
        UIManager:show(chat_input)
        chat_input:onShowKeyboard()
      end,
      hold_callback = function()
        UIManager:show(Notification:new{
          text = _("Start a new chat about this artifact"),
          timeout = 2,
        })
      end,
    })
  end

  -- MD/TXT toggle
  table.insert(simple_view_row2, {
    text_func = function()
      return self.render_markdown and "MD ON" or "TXT ON"
    end,
    id = "toggle_markdown",
    callback = function()
      self:toggleMarkdown()
    end,
    hold_callback = self.default_hold_callback,
  })
  -- Info button (shows metadata popup) - in Row 2 for balanced button distribution
  if self._info_text then
    table.insert(simple_view_row2, {
      text = _("Info"),
      id = "info_cache",
      callback = function()
        local InfoMessage = require("ui/widget/infomessage")
        UIManager:show(InfoMessage:new{
          text = self._info_text,
        })
      end,
      hold_callback = self.default_hold_callback,
    })
  end
  if self.on_open_reader and self.on_edit then
    -- Notebook mode: Open in Reader + Edit buttons
    table.insert(simple_view_row2, {
      text = _("Open in Reader"),
      id = "open_reader",
      callback = function()
        self:onClose()
        self.on_open_reader()
      end,
      hold_callback = self.default_hold_callback,
    })
    table.insert(simple_view_row2, {
      text = _("Edit"),
      id = "edit_notebook",
      callback = function()
        self:onClose()
        self.on_edit()
      end,
      hold_callback = self.default_hold_callback,
    })
  else
    -- Cache mode: Regenerate and/or Open Doc button
    if self.on_regenerate then
      local regen_label = self.regenerate_label or _("Regenerate")
      table.insert(simple_view_row2, {
        text = regen_label,
        id = "regenerate_cache",
        callback = function()
          local ConfirmBox = require("ui/widget/confirmbox")
          UIManager:show(ConfirmBox:new{
            text = T(_("Regenerate this %1?\n\nThe current %1 will be replaced."), self.cache_type_name or _("summary")),
            ok_text = regen_label,
            ok_callback = function()
              self:onClose()
              self.on_regenerate()
            end,
          })
        end,
        hold_callback = self.default_hold_callback,
      })
    end
    if not self._book_open and self._artifact_file then
      -- Book not open: show Open Doc button (alongside Regenerate if eligible)
      table.insert(simple_view_row2, {
        text = _("Open Doc"),
        id = "open_book",
        callback = function()
          self:onClose()
          local ReaderUI = require("apps/reader/readerui")
          ReaderUI:showReader(self._artifact_file)
        end,
        hold_callback = self.default_hold_callback,
      })
    end
    if self.on_delete then
      table.insert(simple_view_row2, {
        text = _("Delete"),
        id = "delete_cache",
        callback = function()
          local ConfirmBox = require("ui/widget/confirmbox")
          UIManager:show(ConfirmBox:new{
            text = T(_("Delete this %1?"), self.cache_type_name or _("summary")),
            ok_text = _("Delete"),
            ok_callback = function()
              self:onClose()
              self.on_delete()
            end,
          })
        end,
        hold_callback = self.default_hold_callback,
      })
    end
  end
  table.insert(simple_view_row2, {
    text = _("Close"),
    callback = function()
      self:onClose()
    end,
    hold_callback = self.default_hold_callback,
  })

  -- Always use two rows (row 2 has MD/TXT toggle + Close at minimum)
  local simple_view_buttons = { simple_view_row1, simple_view_row2 }

  if self._language_control then
    local destinations = self:getSaveDestinations()
    local save = {
      text = #destinations == 1 and destinations[1].text or #destinations > 1 and _("Save…") or _("Save"),
      id = "save_destinations",
      enabled = #destinations > 0,
      opens_submenu = #destinations > 1 or destinations[1] and destinations[1].opens_submenu,
      callback = function(anchor, parent)
        local actions = self:getSaveDestinations()
        local trigger = anchor or self.button_table:getButtonById("save_destinations").dimen
        if #actions == 1 then
          actions[1].callback(trigger:copy(), parent)
        elseif #actions > 1 then
          if parent then
            self:showAdaptiveSubmenu(trigger, _("Save reply"), actions, parent)
          else
            self:showShortMenu(trigger, _("Save reply"), actions)
          end
        end
      end,
    }
    chat_toolbar[2] = save
    if definition_result then
      table.insert(dictionary_actions, 1, save)
    else
      table.insert(dictionary_buttons, 2, save)
    end
  end

  local available = {}
  for _, action in ipairs(dictionary_actions) do
    if action.enabled then
      if action.text_func then action.text = action.text_func() end
      available[#available + 1] = action
    end
  end
  local can_view_vocabulary = self:isDefinitionView() and self:getVocabularyWord() and package.loaded.vocab_notes
  local more = {
    id = "dictionary_actions",
    text = _("More…"),
    callback = function()
      local actions = {}
      for _, action in ipairs(available) do
        if action.text_func then action.text = action.text_func() end
        actions[#actions + 1] = action
      end
      if can_view_vocabulary then
        local count = #self:getVocabularyCards()
        if count > 0 then
          actions[#actions + 1] = {
            id = "vocab_view",
            text = count == 1 and _("View card") or T(_("View cards (%1)"), count),
            callback = function() self:openVocabularyCards() end,
          }
        end
      end
      local max_width = math.min(Screen:scaleBySize(356), self.frame.dimen.w - 2 * Size.margin.default)
      local rows, menu_width = ActionGrid.layout(actions, max_width)
      self:showActionsMenu("dictionary_actions", rows, menu_width)
    end,
  }
  local control = can_view_vocabulary and more or ActionGrid.actionOrMenu(available, more)
  if control then
    if control.opens_submenu then
      local callback = control.callback
      control.callback = function() callback(self.button_table:getButtonById(control.id).dimen:copy()) end
    end
    table.insert(dictionary_buttons, control)
  end

  local layout = package.loaded.kindle_action_layout
  local chat_menu = chat_toolbar[4]
  if layout then
    for _, trigger in ipairs({ chat_menu, more }) do
      trigger.font_size = 18
      trigger.label_padding = Size.padding.large
      layout.compactTrigger(trigger)
    end
    for _, row in ipairs({ chat_toolbar, dictionary_buttons }) do
      for _, button in ipairs(row) do
        button.font_size = button.font_size or 18
        button.font_bold = button.font_bold == true
      end
    end
  end

  local buttons = {}
  for _, row in ipairs(self.buttons_table or {}) do
    local copy = {}
    for _, button in ipairs(row) do
      local entry = {}
      for key, value in pairs(button) do
        entry[key] = value
      end
      copy[#copy + 1] = entry
    end
    buttons[#buttons + 1] = copy
  end
  if self.add_default_buttons or not self.buttons_table then
    -- Use minimal buttons in minimal mode, translate buttons in translate mode, simple view in simple mode, otherwise full default buttons
    if self.minimal_buttons then
      local height = ActionGrid.buttonHeight()
      for _, button in ipairs(dictionary_buttons) do
        button.height = height
      end
      if layout then
        local width = self.width - 2 * self.button_padding
        local row = layout.fit(dictionary_buttons, width)
        if row then
          buttons[#buttons + 1] = row
        else
          local reading_actions, other = {}, {}
          for _, action in ipairs(dictionary_buttons) do
            local group = (action.id == "vocab_add" or action.id == "open_in_chat") and reading_actions or other
            group[#group + 1] = action
          end
          for _, group in ipairs({ reading_actions, other }) do
            for _, fitted in ipairs(layout.toolbarRows(group, width)) do
              buttons[#buttons + 1] = fitted
            end
          end
        end
      elseif self._language_control then
        local width = self.width - 2 * self.button_padding
        local total = Size.line.medium * (#dictionary_buttons - 1)
        for _, button in ipairs(dictionary_buttons) do
          button.width = math.max(button.min_width or 0,
            button.text and ActionGrid.labelWidth(button.text, button.font_bold) or ActionGrid.target())
          total = total + button.width
        end
        if total > width then
          local split = #dictionary_buttons - 2
          buttons[#buttons + 1] = { unpack(dictionary_buttons, 1, split) }
          buttons[#buttons + 1] = { unpack(dictionary_buttons, split + 1) }
        else
          local extra = math.floor((width - total) / #dictionary_buttons)
          for _, button in ipairs(dictionary_buttons) do button.width = button.width + extra end
          buttons[#buttons + 1] = dictionary_buttons
        end
      else
        buttons[#buttons + 1] = dictionary_buttons
      end
    elseif self.simple_view then
      for _idx, row in ipairs(simple_view_buttons) do
        table.insert(buttons, row)
      end
    elseif self.translate_view then
      local toolbar = self:getTranslateToolbar()
      local rows = layout and layout.toolbarRows(toolbar, self.width - 2 * self.button_padding) or { toolbar }
      for _, row in ipairs(rows) do buttons[#buttons + 1] = row end
    else
      local toolbar_width = self.width - 2 * self.button_padding
      for _, button in ipairs(chat_toolbar) do
        button.height = ActionGrid.buttonHeight()
      end
      local reply_width = ActionGrid.labelWidth(chat_toolbar[1].text, true)
      -- Save changes label without rebuilding the toolbar.
      local save_width = self._language_control and ActionGrid.labelWidth(chat_toolbar[2].text)
        or math.max(ActionGrid.labelWidth(_("Save")), ActionGrid.labelWidth(_("Saved")), ActionGrid.labelWidth(_("Autosaved")))
      local secondary_width = math.max(ActionGrid.labelWidth(chat_menu.text), ActionGrid.labelWidth(chat_toolbar[5].text))
      local sep = Size.line.medium
      local spare = toolbar_width - reply_width - save_width - 3 * secondary_width - 4 * sep
      if self._language_control and layout then
        local label = chat_menu.text
        chat_menu.text, chat_menu.icon = nil, "appbar.menu"
        chat_menu.label_padding = nil
        chat_menu.hold_callback = function()
          UIManager:show(Notification:new{ text = label })
        end
        local actions = { chat_toolbar[3], chat_toolbar[2], chat_toolbar[1], chat_menu }
        if navigation then
          local all = { actions[1], actions[2], navigation[1], navigation[2], actions[3], actions[4] }
          local row = layout.fit(all, toolbar_width)
          if row then
            buttons[#buttons + 1] = row
          else
            buttons[#buttons + 1] = layout.fit(navigation, toolbar_width)
            for _, toolbar_row in ipairs(layout.toolbarRows(actions, toolbar_width)) do
              buttons[#buttons + 1] = toolbar_row
            end
          end
        else
          for _, row in ipairs(layout.toolbarRows(actions, toolbar_width)) do
            buttons[#buttons + 1] = row
          end
        end
      elseif self._language_control then
        local copy_button = chat_toolbar[3]
        local copy_width = ActionGrid.target()
        local extra = toolbar_width - reply_width - save_width - copy_width - secondary_width - 3 * sep
        if extra >= 0 then
          local share = math.floor(extra / 5)
          chat_toolbar[2].width = save_width + share
          copy_button.width = copy_width + share
          chat_toolbar[4].width = secondary_width + share
          buttons[#buttons + 1] = { copy_button, chat_toolbar[2], chat_toolbar[1], chat_toolbar[4] }
        else
          buttons[#buttons + 1] = { copy_button, chat_toolbar[2], chat_toolbar[4] }
          buttons[#buttons + 1] = { chat_toolbar[1] }
        end
      elseif spare >= 0 then
        if layout then chat_toolbar[3].width = ActionGrid.target() end
        chat_toolbar[1].width = reply_width + math.floor(spare / 5)
        chat_toolbar[2].width = save_width + math.floor(spare / 5)
        buttons[#buttons + 1] = chat_toolbar
      else
        if toolbar_width >= reply_width + save_width + sep then
          chat_toolbar[2].width = math.max(save_width, math.floor(toolbar_width / 2))
          buttons[#buttons + 1] = { chat_toolbar[1], chat_toolbar[2] }
        else
          buttons[#buttons + 1] = { chat_toolbar[1] }
          buttons[#buttons + 1] = { chat_toolbar[2] }
        end
        if layout then chat_toolbar[3].width = ActionGrid.target() end
        if toolbar_width >= 3 * secondary_width + 2 * sep then
          buttons[#buttons + 1] = { chat_toolbar[3], chat_toolbar[4], chat_toolbar[5] }
        else
          buttons[#buttons + 1] = { chat_toolbar[3], chat_toolbar[5] }
          buttons[#buttons + 1] = { chat_toolbar[4] }
        end
      end
    end
  end
  for _, row in ipairs(buttons) do
    if layout then layout.styleToolbar(row) end
    for i, button in ipairs(row) do
      button.font_bold = button.font_bold == true
      local next_button = row[i + 1]
      if next_button and (self.minimal_buttons or explain or self.translate_view
          or chat_menu.icon and (button == chat_toolbar[3] or next_button == chat_menu)) then
        button.no_vertical_sep = false
      end
    end
  end
  self.button_table = ButtonTable:new {
    width = self.width - 2 * self.button_padding,
    buttons = buttons,
    zero_sep = true,
    show_parent = self,
  }

  -- Disable save button if auto-save is active for this chat:
  -- auto_save_all_chats, OR auto_save_chats + already saved once
  -- Skipped chats (storage_key = "__SKIP__") should always allow manual save
  -- Expanded-from-skip chats should also allow manual save initially
  local features = self.configuration and self.configuration.features
  local auto_save_active = features and (
    features.auto_save_all_chats or
    (features.auto_save_chats ~= false and features.chat_saved)
  )
  local skip_save = features and features.storage_key == "__SKIP__"
  local expanded_from_skip = features and features.expanded_from_skip
  if auto_save_active and not skip_save and not expanded_from_skip then
    local save_button = self.button_table:getButtonById("save_chat")
    if save_button then
      save_button:disable()
    end
  end

  local textw_height = self.height - titlebar:getHeight() - self.button_table:getSize().h
  local body = VerticalGroup:new{ titlebar }
  self._passage_button = nil
  if not explain and not self._show_sent_book_text and features and features._assistant_passage_preview and self.original_highlighted_text
      and self.original_highlighted_text ~= "" then
    local quote = package.loaded.kindle_quote_style
    local selection = self.original_highlighted_text
    local nearby = features._compose_nearby_text or features._original_context
    local has_nearby = hasNearbyText(selection, nearby)
    local tap_size = ActionGrid.target()
    local label = has_nearby and _("Nearby text…") or _("Read passage…")
    local font_size = 16
    local gap = Size.padding.small
    local width = self.width - 2 * self.text_padding
    local button_width = ActionGrid.labelWidth(label, true, nil, font_size)
    local beside = button_width + gap <= width / 2
    local preview, has_more = getPassagePreview(quote, selection, nearby, width,
      beside and button_width + gap or 0)
    local preview_group = preview
    if has_more then
      self._passage_button = Button:new{
        text = label,
        width = beside and button_width or width,
        height = tap_size,
        padding = 0,
        bordersize = 0,
        background = quote and quote.background or Blitbuffer.COLOR_WHITE,
        text_font_size = font_size,
        text_font_bold = true,
        callback = function() self:showPassageContext() end,
      }
      if beside then
        preview_group = HorizontalGroup:new{
          align = "center", preview, HorizontalSpan:new{ width = gap }, self._passage_button,
        }
      else
        preview_group = VerticalGroup:new{ preview, self._passage_button }
      end
      if self.button_table.layout then
        -- The quote is above the toolbar. Preserve the current toolbar focus.
        table.insert(self.button_table.layout, 1, { self._passage_button })
        self.button_table.selected.y = self.button_table.selected.y + 1
      end
    end
    local inset = quote and quote.panel(preview_group, self.text_padding) or FrameContainer:new{
      bordersize = 0, padding = self.text_padding, preview_group,
    }
    body[#body + 1] = inset
    textw_height = textw_height - inset:getSize().h
  end

  -- For dictionary popup with RTL language, detect early for IPA fix
  local dict_lang = self.configuration and self.configuration.features
      and self.configuration.features.dictionary_language
  local is_rtl_lang = Languages.isRTL(dict_lang)
  local needs_rtl_fix = (self.compact_view or self.dictionary_view) and is_rtl_lang

  if self.render_markdown then
    -- Convert Markdown to HTML and render in a ScrollHtmlWidget
    -- 1. Auto-linkify plain URLs, 2. Escape non-link brackets, 3. Convert tables
    local source_text = self.text
    -- Fix IPA BiDi issues before HTML conversion when RTL dictionary language
    if needs_rtl_fix then
      source_text = fixIPABidi(source_text)
    end
    local html_body, err = renderMarkdown(source_text)
    if err then
      logger.warn("ChatGPTViewer: could not generate HTML", err)
      -- Fallback to plain text if HTML generation fails
      html_body = "<pre>" .. util.htmlEscape(self.text or "Missing text.") .. "</pre>"
    end
    -- For dictionary popup with RTL language, use "starts with RTL" detection
    local bidi_opts = { use_starts_with_rtl = needs_rtl_fix }
    html_body = addHtmlBidiAttributes(html_body, bidi_opts)
    self.scroll_text_w = ScrollHtmlWidget:new {
      html_body = html_body,
      css = getViewerCSS(self.text_align),
      default_font_size = Screen:scaleBySize(self.markdown_font_size),
      width = self.width - 2 * self.text_padding - 2 * self.text_margin,
      height = textw_height - 2 * self.text_padding - 2 * self.text_margin,
      dialog = self,
      highlight_text_selection = true,
      html_link_tapped_callback = handleLinkTap,
    }
  else
    -- If not rendering Markdown, optionally strip markdown syntax for cleaner display
    local display_text = self._display_override == nil and self.strip_markdown_in_text_mode
        and stripMarkdown(self.text, self.para_direction_rtl) or self.text
    -- Fix IPA BiDi issues when RTL dictionary language
    if needs_rtl_fix then
      display_text = fixIPABidi(display_text)
    end
    self.scroll_text_w = ScrollTextWidget:new {
      text = display_text,
      face = self.text_face,
      fgcolor = self.fgcolor,
      line_height = 0.2,  -- Denser than default 0.3 to match markdown view
      width = self.width - 2 * self.text_padding - 2 * self.text_margin,
      height = textw_height - 2 * self.text_padding - 2 * self.text_margin,
      dialog = self,
      alignment = self.alignment,
      justified = self.justified,
      lang = self.lang,
      para_direction_rtl = self.para_direction_rtl,
      auto_para_direction = self.auto_para_direction,
      alignment_strict = self.alignment_strict,
      scroll_callback = self._buttons_scroll_callback,
      highlight_text_selection = true,
    }
  end
  if navigation then self:bindAnswerNavigation() end

  self.textw = FrameContainer:new {
    padding = self.text_padding,
    margin = self.text_margin,
    bordersize = 0,
    self.scroll_text_w
  }

  body[#body + 1] = CenterContainer:new{
    dimen = Geom:new{ w = self.width, h = self.textw:getSize().h },
    self.textw,
  }
  body[#body + 1] = CenterContainer:new{
    dimen = Geom:new{ w = self.width, h = self.button_table:getSize().h },
    self.button_table,
  }
  self.frame = FrameContainer:new{
    radius = Size.radius.window,
    padding = 0,
    margin = 0,
    background = Blitbuffer.COLOR_WHITE,
    body,
  }
  self.movable = MovableContainer:new {
    -- We'll handle these events ourselves, and call appropriate
    -- MovableContainer's methods when we didn't process the event
    ignore_events = {
      -- These have effects over the text widget, and may
      -- or may not be processed by it
      "swipe", "hold", "hold_release", "hold_pan",
      -- These do not have direct effect over the text widget,
      -- but may happen while selecting text: we need to check
      -- a few things before forwarding them
      "touch", "pan", "pan_release",
    },
    self.frame,
  }
  self[1] = WidgetContainer:new {
    align = self.align,
    dimen = self.region,
    self.movable,
  }
end

function ChatGPTViewer:bindAnswerNavigation()
  if not self:isExplainResult() then return end
  local top = self.button_table:getButtonById("top")
  local bottom = self.button_table:getButtonById("bottom")
  if not top or not bottom then return end
  local bar = self.scroll_text_w.v_scroll_bar
  local function update(button, enabled)
    if button.enabled == enabled then return end
    if enabled then button:enable() else button:disable() end
    if UIManager:isWidgetShown(self) then UIManager:setDirty(self, "ui", button.dimen) end
  end
  local set = bar.set
  bar.set = function(scrollbar, low, high)
    set(scrollbar, low, high)
    update(top, low > 0)
    update(bottom, high < 1)
  end
  bar:set(bar.low, bar.high)
end

function ChatGPTViewer:markChatSaved(autosave)
  local button = self.button_table and self.button_table:getButtonById("save_chat")
  if button then
    button:setText(autosave and _("Autosaved") or _("Saved"), button.width)
    button:disable()
    UIManager:setDirty(self, function()
      return "ui", button.dimen
    end)
  end
end

function ChatGPTViewer.closeComposerOverlay(composer)
  local overlay = composer._assistant_overlay
  composer._assistant_overlay = nil
  if overlay then UIManager:close(overlay) end
end

local function setOverlayReopen(viewer, reopen)
  viewer._assistant_reopen = function(new_owner)
    local bar = viewer.scroll_text_w.v_scroll_bar
    local low, high = bar.low, bar.high
    local ratio = viewer._assistant_scroll_ratio
    if high - low < 1 then
      ratio = low == 0 and 0 or (high == 1 and 1 or (low + high) / 2)
    end
    local reopened = reopen(new_owner)
    if reopened and ratio then
      reopened._assistant_scroll_ratio = ratio
      reopened.scroll_text_w:scrollToRatio(ratio)
    end
  end
end

local function setComposerOverlay(viewer, composer, keyboard_visible, reopen)
  if not composer then return end
  composer._assistant_overlay = viewer
  setOverlayReopen(viewer, reopen)
  viewer._assistant_keyboard_visible = keyboard_visible
  local close_widget = viewer.onCloseWidget
  viewer.onCloseWidget = function(dialog)
    close_widget(dialog)
    if composer._assistant_overlay == dialog then
      composer._assistant_overlay = nil
      if keyboard_visible and UIManager:isWidgetShown(composer) then composer:onShowKeyboard() end
    end
  end
end

local function clearTextHighlight(viewer)
  local scroll = viewer.scroll_text_w
  local inner = scroll and (scroll.htmlbox_widget or scroll.text_widget)
  if inner and inner.clearHighlight and inner:clearHighlight() then
    inner:redrawHighlight()
  end
end

local RequestOptionsView = TextViewer:extend{}

function RequestOptionsView:onShow()
  UIManager:setDirty(self, function() return "ui", self.frame.dimen end)
  return true
end

function RequestOptionsView:onCloseWidget()
  UIManager:setDirty(nil, function()
    if self.frame.dimen then return "ui", self.frame.dimen end
  end)
end

function RequestOptionsView:handleTextSelection(text)
  clearTextHighlight(self)
  if Device:hasClipboard() then
    Device.input.setClipboardText(text)
    UIManager:show(Notification:new{ text = _("Copied to clipboard.") })
  end
end

function RequestOptionsView:init(reinit)
  -- Reuse the native title, controls and dismissal. Paginate the styled sections
  -- together so long quotations can be read with one scrollbar.
  local text = self.text
  self.text = ""
  TextViewer.init(self, reinit)
  self.key_events.ShowMenu = nil
  self.text = text
  local plain = self.scroll_text_w
  local css = [[
@page { margin: 0; font-family: 'Noto Sans'; }
body { margin: 0; line-height: 1.3; }
h2 { font-size: 1em; font-weight: bold; margin: 0 0 0.3em; page-break-after: avoid; }
p { margin: 0; }
.request-section { margin: 0 0 0.85em; }
.request-quote { background-color: #eee; color: #333; padding: 0.35em 0.55em; }
]]
  local function createScroll(height)
    return ScrollHtmlWidget:new{
      html_body = self.request_html,
      css = css,
      default_font_size = Screen:scaleBySize(self.text_font_size),
      width = plain.width,
      height = height,
      dialog = self,
      highlight_text_selection = true,
    }
  end
  local scroll = createScroll(plain.height)
  if self.fit_passage then
    local used_height = scroll:getSinglePageHeight()
    if used_height then
      local fit_height = math.max(ActionGrid.target(), used_height + Size.padding.default)
      if fit_height < plain.height then
        scroll:free()
        scroll = createScroll(fit_height)
      end
    end
  end
  plain:free()
  -- The native viewer queued a refresh for the temporary text widget. Its
  -- geometry will be read after painting, so use the rendered widget's region.
  plain.dimen = scroll.dimen
  self.scroll_text_w = scroll
  self.textw[1] = scroll
  local quote = package.loaded.kindle_quote_style
  if quote and quote.enablePan then
    RequestScroll.enable(scroll, self.textw, quote)
    if self.ges_events.HoldPanText then
      self.ges_events.HoldPanText[1].ges = "hold_pan"
    end
  end
  self.frame[1][2].dimen.h = self.textw:getSize().h
  self.frame[1]:resetLayout()
end

function ChatGPTViewer.showRequestOptions(selection, nearby, included, options)
  local composer = options.composer
  local keyboard_visible = composer and composer:isKeyboardVisible()
  if keyboard_visible then composer:onCloseKeyboard() end
  local rows = {}
  local sections, html = {}, {}
  local function addSection(title, body, is_quote)
    sections[#sections + 1] = title ~= "" and title .. "\n" .. body or body
    html[#html + 1] = '<div class="request-section">'
      .. (title ~= "" and '<h2>' .. util.htmlEscape(title) .. '</h2>' or '')
      .. (is_quote and '<div class="request-quote">' or '')
      .. (body ~= "" and '<p>' .. util.htmlEscape(body):gsub("\n", "<br/>") .. '</p>' or '')
      .. (is_quote and '</div>' or '') .. '</div>'
  end
  local book = options.book
  if book and book.title and not options.compact then
    local author = book.author and book.author ~= "" and "\n" .. book.author or ""
    addSection(_("Book"), book.title .. author)
  end
  local before, after = splitNearbySelection(selection, nearby)
  local has_nearby = hasNearbyText(selection, nearby)
  if options.sent_sources then
    local kinds = {
      { "selection", _("Selected text") },
      { "nearby", _("Nearby text") },
      { "page", _("Page text") },
      { "book", _("Book text") },
      { "summary", _("Document summary") },
      { "highlights", _("Highlights") },
      { "annotations", _("Annotations") },
    }
    local excerpt_heading = _("%1 (excerpt)")
    for _, entry in ipairs(kinds) do
      local kind, label = unpack(entry)
      for _, source in ipairs(options.sent_sources) do
        if source.kind == kind then
          local excerpt = source.text
          if kind == "nearby" then
            local preceding, following = splitNearbySelection(selection, excerpt)
            if preceding then excerpt = util.trim(preceding .. "[…]" .. following) end
          end
          local heading = source.truncated and T(excerpt_heading, label) or label
          addSection(heading, excerpt, true)
        end
      end
    end
  elseif options.regenerate then
    local excerpt = before and before .. (#selection > 256 and "[…]" or markPassage(selection)) .. after or nearby
    addSection(options.was_sent and _("Nearby text used") or _("Nearby text available"), excerpt, true)
  else
    if (not before or not has_nearby) and selection and selection ~= "" then
      addSection(options.compact and not has_nearby and "" or _("Selected passage"), selection, true)
    end
    if has_nearby then
      addSection(options.compact and "" or _("Nearby text"), before and before .. markPassage(selection) .. after or nearby, true)
    end
  end
  local viewer
  if options.regenerate then
    rows[1] = {}
    for _, choice in ipairs({
      { id = "selection_only", text = _("Without nearby text"), nearby = false },
      { id = "with_nearby", text = _("With nearby text"), nearby = true },
    }) do
      rows[1][#rows[1] + 1] = {
        text = choice.text,
        id = choice.id,
        height = ActionGrid.buttonHeight(),
        font_bold = false,
        callback = function()
          viewer:onClose()
          options.regenerate(choice.nearby)
        end,
      }
    end
  elseif has_nearby and options.apply then
    local function nearbyLabel()
      return included and _("Nearby text: included") or _("Nearby text: excluded")
    end
    rows[1] = {{
      text = nearbyLabel(),
      id = "nearby_text",
      height = ActionGrid.buttonHeight(),
      callback = function()
        included = not included
        local button = viewer.button_table:getButtonById("nearby_text")
        button:setText(nearbyLabel(), button.width)
        UIManager:setDirty(viewer, "ui", button.dimen)
      end,
    }}
    rows[2] = {{
      text = _("Cancel"),
      id = "close",
      height = ActionGrid.buttonHeight(),
      callback = function() viewer:onClose() end,
    }, {
      text = _("Apply"),
      id = "apply",
      height = ActionGrid.buttonHeight(),
      callback = function()
        options.apply(included, composer)
        viewer:onClose()
      end,
    }}
  else
    rows[1] = {{
      text = _("Close"),
      id = "close",
      height = ActionGrid.buttonHeight(),
      callback = function() viewer:onClose() end,
    }}
  end
  local viewer_type = #html > 0 and RequestOptionsView or TextViewer
  local height = options.compact and UIConstants.COMPACT_DIALOG_HEIGHT() or UIConstants.CHAT_HEIGHT()
  local width = options.compact and math.floor(Screen:getWidth() * 0.82) or UIConstants.CHAT_WIDTH()
  local anchor
  if options.sent_sources and options.owner then
    local owner = options.owner
    local header_height = owner._titlebar:getHeight()
    local frame_height = owner.frame:getSize().h
    local gap = Size.margin.default
    local header = owner._titlebar.dimen
    local screen_height = Screen:getHeight()
    local header_y = header and header.y or math.floor((screen_height - frame_height) / 2)
    local above = header_y - gap
    local below = screen_height - header_y - header_height - gap
    local body = frame_height - header_height - owner.button_table:getSize().h - 3 * gap
    local available = math.min(body, below)
    local pop_down = true
    if available < 3 * ActionGrid.buttonHeight() then
      -- A short answer can contain a long source. Use the larger space
      -- around its title when the source needs to extend outside the answer.
      pop_down = below >= above
      available = math.max(above, below)
    end
    height = math.min(height, available)
    anchor = function()
      local painted_header = owner._titlebar.dimen
      return Geom:new{
        x = math.floor((Screen:getWidth() - width) / 2),
        y = painted_header.y - gap,
        w = width,
        h = painted_header.h + 2 * gap,
      }, pop_down
    end
  end
  viewer = viewer_type:new{
    title = options.sent_sources and _("Book text sent")
      or options.regenerate and _("Regenerate")
      or options.compact and (has_nearby and _("Nearby text") or _("Selected passage"))
      or _("Request options"),
    show_menu = false,
    text = table.concat(sections, "\n\n"),
    request_html = addHtmlBidiAttributes(table.concat(html), { use_starts_with_rtl = true }),
    fit_passage = options.compact,
    width = width,
    anchor = anchor,
    height = height,
    buttons_table = rows,
  }
  if options.owner then
    setOverlayReopen(viewer, function(new_owner) return options.reopen(new_owner, included) end)
    options.owner:showOwnedMenu(viewer)
  else
    if options.reopen then setOverlayReopen(viewer, options.reopen) end
    setComposerOverlay(viewer, composer, keyboard_visible, function(new_composer)
      return ChatGPTViewer.showRequestOptions(selection, nearby, included, {
        apply = options.apply, composer = new_composer, book = book,
      })
    end)
    UIManager:show(viewer)
  end
  return viewer
end

function ChatGPTViewer:showPassageContext()
  local features = self.configuration.features
  return ChatGPTViewer.showRequestOptions(self.original_highlighted_text,
    features._compose_nearby_text or features._original_context, nil, {
      compact = true, owner = self, reopen = ChatGPTViewer.showPassageContext,
    })
end

function ChatGPTViewer:getSentBookTextAction()
  return {
    text = _("Book text sent") .. "…",
    id = "sent_book_text",
    enabled = true,
    callback = function() self:showSentBookText() end,
  }
end

function ChatGPTViewer:onShowSentBookText()
  self:showSentBookText()
  return true
end

function ChatGPTViewer:showSentBookText()
  local history = self._message_history or self.original_history
  local sources = self.sent_book_sources or (history and history:getBookSources())
  if not sources or #sources == 0 then return end
  return ChatGPTViewer.showRequestOptions(self.original_highlighted_text, nil, nil, {
    compact = true, owner = self, sent_sources = sources, reopen = ChatGPTViewer.showSentBookText,
  })
end

function ChatGPTViewer:getRegenerateAction()
  local selection = self.original_highlighted_text
  local nearby = (self.configuration.features or {})._original_context
  local has_nearby = hasNearbyText(selection, nearby)
  return {
    text = has_nearby and _("Regenerate…") or _("Regenerate"),
    id = "regenerate",
    enabled = self.configuration._rerun_action and selection and selection ~= "",
    callback = function()
      if has_nearby then self:showReadingRegenerate() else self:rerunAction() end
    end,
  }
end

function ChatGPTViewer:showReadingRegenerate()
  local config = self.configuration
  local features = config.features
  local history = self._message_history or self.original_history
  local nearby = features._original_context
  local was_sent = false
  for _, source in ipairs(history and history:getBookSources() or {}) do
    if source.kind == "nearby" then
      if not source.truncated then nearby = source.text end
      was_sent = true
      break
    end
  end
  if not history then
    was_sent = features.dictionary_context_mode ~= "none"
      and hasNearbyText(self.original_highlighted_text, features.dictionary_context)
  end
  return ChatGPTViewer.showRequestOptions(self.original_highlighted_text, nearby, nil, {
    compact = true,
    was_sent = was_sent,
    owner = self,
    reopen = ChatGPTViewer.showReadingRegenerate,
    regenerate = function(enabled)
      self:rerunAction(nil, function(request)
        ChatGPTViewer.setRequestNearby(request, nearby, enabled)
      end)
    end,
  })
end

function ChatGPTViewer.showPartialResponse(partial, options)
  local composer = options.composer
  local keyboard_visible = composer and composer:isKeyboardVisible()
  if keyboard_visible then composer:onCloseKeyboard() end
  local viewer
  local buttons = {}
  if options.edit or composer then
    buttons[#buttons + 1] = {
      text = _("Edit question"),
      id = "edit_question",
      callback = function()
        viewer:onClose()
        if options.edit then options.edit() end
      end,
    }
  end
  buttons[#buttons + 1] = {
    text = _("Copy partial"),
    id = "copy_partial",
    callback = function() Device.input.setClipboardText(partial) end,
  }
  if options.retry then
    buttons[#buttons + 1] = {
      text = _("Retry"),
      id = "retry",
      callback = function()
        viewer:onClose()
        options.retry()
      end,
    }
  end
  local reason = not options.stopped and options.err
  local width = UIConstants.CHAT_WIDTH()
  viewer = TextViewer:new{
    title = options.stopped and _("Stopped · partial answer") or _("Failed · partial answer"),
    show_menu = false,
    text = reason and reason .. "\n\n" .. partial or partial,
    width = width,
    height = UIConstants.CHAT_HEIGHT(),
    buttons_table = ActionGrid.layout(buttons, width - 2 * Size.margin.default),
  }
  setComposerOverlay(viewer, composer, keyboard_visible, function(new_composer)
    return ChatGPTViewer.showPartialResponse(partial, {
      composer = new_composer, edit = options.edit, retry = options.retry,
      err = options.err, stopped = options.stopped,
    })
  end)
  UIManager:show(viewer)
  if options.scroll_ratio then viewer.scroll_text_w:scrollToRatio(options.scroll_ratio) end
  if not composer and not options.owner then
    local height = viewer.height
    local function reflow()
      if not UIManager:isWidgetShown(viewer) then return end
      if viewer.width == UIConstants.CHAT_WIDTH() and height == UIConstants.CHAT_HEIGHT() then return end
      local low, high = viewer.scroll_text_w.text_widget:getVisibleHeightRatios()
      options.scroll_ratio = low > 0 and (high == 1 and 1 or (low + high) / 2) or nil
      viewer:onClose()
      ChatGPTViewer.showPartialResponse(partial, options)
    end
    local function scheduleReflow()
      UIManager:unschedule(reflow)
      UIManager:nextTick(reflow)
    end
    viewer.onSetRotationMode = scheduleReflow
    viewer.onScreenResize = scheduleReflow
  end
  return viewer
end

function ChatGPTViewer:showRequestFailure(failure)
  if self._recreating and _G.ActiveChatViewer == self then
    self._request_failure = failure
    return
  end
  if not UIManager:isWidgetShown(self) then return end
  if self._request_failure_dialog then UIManager:close(self._request_failure_dialog) end
  local function retry()
    if failure.retry then
      failure.retry(self)
    else
      self.onAskQuestion(self, self.reply_draft)
    end
  end
  local dialog
  local edit = not failure.retry and function() self:askAnotherQuestion() end or nil
  if failure.partial then
    dialog = ChatGPTViewer.showPartialResponse(failure.partial, {
      retry = retry, edit = edit, owner = self, stopped = failure.stopped, err = failure.err,
      scroll_ratio = failure.scroll_ratio,
    })
  elseif failure.retry then
    local ConfirmBox = require("ui/widget/confirmbox")
    dialog = ConfirmBox:new{
      text = failure.stopped and _("Regeneration stopped.") or _("Could not regenerate the answer.") .. "\n" .. failure.err,
      ok_text = _("Retry"),
      cancel_text = _("Keep answer"),
      ok_callback = retry,
    }
    UIManager:show(dialog)
  else
    dialog = showChoiceDialog(_("Failed to get response") .. "\n" .. (failure.err or _("Unknown error")), {
      { text = _("Edit question…"), callback = edit },
      { text = _("Retry"), callback = retry },
    }, self.width - 2 * Size.margin.default)
  end

  self._request_failure_dialog = dialog
  self._visible_request_failure = failure
  local onCloseWidget = dialog.onCloseWidget
  dialog.onCloseWidget = function(closed)
    if self._request_failure_dialog == closed then
      self._request_failure_dialog = nil
      self._visible_request_failure = nil
    end
    onCloseWidget(closed)
  end
end

function ChatGPTViewer:showReplyFailure(err, partial, stopped)
  self:showRequestFailure{ err = err, partial = partial, stopped = stopped }
end

function ChatGPTViewer:showAttachedPassage(composer, can_apply)
  local features = self.configuration.features or {}
  local apply
  if can_apply then
    apply = function(enabled, dialog) dialog._assistant_reply_owner.include_reply_nearby = enabled end
  end
  return ChatGPTViewer.showRequestOptions(self.original_highlighted_text, features._compose_nearby_text
    or features._original_context, self.include_reply_nearby, {
      apply = apply, composer = composer, book = features.book_metadata,
      owner = not composer and self or nil,
      reopen = function(owner) return owner:showAttachedPassage() end,
    })
end

function ChatGPTViewer:askAnotherQuestion()
  if self._reply_pending or (self._message_history and self._message_history._pending_reply) then return end
  local input_dialog
  local selection = self.original_highlighted_text
  local buttons = {{
    {
      text = _("Cancel"),
      id = "close",
      height = ActionGrid.buttonHeight(),
      font_bold = false,
      callback = function() UIManager:close(input_dialog) end,
    },
    {
      text = _("Send"),
      id = "send",
      height = ActionGrid.buttonHeight(),
      is_enter_default = true,
      callback = function()
        local text = input_dialog:getInputText()
        if not self.onAskQuestion or self._reply_pending then return end
        if not text or not text:find("%S") then
          UIManager:show(InfoMessage:new{ text = _("Type a reply first."), timeout = 2 })
          return
        end
        self.reply_draft = text
        UIManager:close(input_dialog)
        self.onAskQuestion(self, text)
      end,
    },
  }}
  if selection and selection ~= "" then
    table.insert(buttons, 1, {{
      text = _("Attached passage…"),
      id = "attached_passage",
      height = ActionGrid.buttonHeight(),
      font_bold = false,
      callback = function() self:showAttachedPassage(input_dialog, true) end,
    }})
  end
  input_dialog = InputDialog:new {
    title = self.title == _("Explain") and _("Reply in Chat") or _("Reply"),
    input = self.reply_draft or "",
    input_hint = _("Type your reply..."),
    allow_newline = true,
    use_available_height = true,
    width = UIConstants.DIALOG_WIDTH(),
    buttons = buttons,
    view_pos_callback = function(top_line, charpos)
      if charpos then
        self.reply_cursor = charpos
      else
        return 1, self.reply_cursor
      end
    end,
    onCloseWidget = function(dialog)
      ChatGPTViewer.closeComposerOverlay(dialog)
      local draft = dialog:getInputText()
      self.reply_draft = draft ~= "" and draft or nil
      self._reply_dialog = nil
      InputDialog.onCloseWidget(dialog)
    end,
  }
  self._reply_dialog = input_dialog
  input_dialog._assistant_reply_owner = self
  input_dialog._input_widget._frame_textwidget.color = Blitbuffer.COLOR_GRAY
  UIManager:show(input_dialog)
  if self.reply_cursor then input_dialog._input_widget:moveCursorToCharPos(self.reply_cursor) end
  if self._restore_reply_keyboard ~= false then input_dialog:onShowKeyboard() end
  self._restore_reply_keyboard = nil
end

function ChatGPTViewer:onCloseWidget()
  local parent = self._vocabulary_parent
  if _G.ActiveChatViewer == self and not self._recreating then
    local ownership = package.loaded.kindle_dialog_ownership
    _G.ActiveChatViewer = nil
    local ancestor = parent
    while getmetatable(ancestor) == ChatGPTViewer do
      if UIManager:isWidgetShown(ancestor) and not (ownership and ownership.isClosing(ancestor)) then
        _G.ActiveChatViewer = ancestor
        if ancestor._pending_screen_change then
          local viewer = ancestor
          UIManager:nextTick(function()
            if _G.ActiveChatViewer == viewer and UIManager:isWidgetShown(viewer) then
              viewer:_handleScreenChange()
            end
          end)
        end
        break
      end
      ancestor = ancestor._vocabulary_parent
    end
  end
  if self._reply_dialog then
    UIManager:close(self._reply_dialog)
  end
  if self._request_failure_dialog then
    UIManager:close(self._request_failure_dialog)
  end
  ActionMenu.close(self)
  if parent and parent.refreshVocabularyAction and UIManager:isWidgetShown(parent) then
    parent:refreshVocabularyAction()
  end
  UIManager:setDirty(nil, function()
    return "ui", self.frame.dimen
  end)
end

-- Calculate dynamic height for translate view (Wikipedia-style sizing)
-- Estimates content height based on text length and caps at max available height
-- Returns height that fits content or max, whichever is smaller
function ChatGPTViewer:calculateDynamicHeight()
  local max_height = UIConstants.CHAT_HEIGHT()  -- Maximum: Wikipedia-style full height

  -- Estimate chrome height (title bar + buttons + padding)
  -- Estimate space for the title, toolbar, and content padding.
  local chrome_height = Screen:scaleBySize(170)

  -- If no text, use a reasonable default
  if not self.text or self.text == "" then
    -- Minimum height: enough for chrome + a few lines
    return math.min(Screen:scaleBySize(300), max_height)
  end

  -- Estimate line height based on font size
  -- Default markdown font is 20, gives roughly 1.5x for line height with spacing
  local font_size = self.markdown_font_size or 20
  local estimated_line_height = Screen:scaleBySize(math.floor(font_size * 1.8))

  -- Estimate content width (width minus padding/margins)
  local content_width = self.width and (self.width - Screen:scaleBySize(40)) or (Screen:getWidth() * 0.85)

  -- Estimate characters per line (rough: ~0.5 of font size per character on average)
  local chars_per_line = math.floor(content_width / (font_size * 0.6))
  chars_per_line = math.max(chars_per_line, 20)  -- Minimum reasonable chars per line

  -- Estimate number of lines from text length
  -- Account for line breaks in text
  local text_length = #self.text
  local newline_count = select(2, self.text:gsub("\n", "\n"))
  local estimated_lines = math.ceil(text_length / chars_per_line) + newline_count

  -- Calculate estimated content height
  local content_height = estimated_lines * estimated_line_height

  -- Add chrome and some padding
  local total_height = content_height + chrome_height + Screen:scaleBySize(40)

  -- Minimum height: at least enough to show something useful
  local min_height = Screen:scaleBySize(250)

  -- Return clamped height
  return math.max(min_height, math.min(total_height, max_height))
end

-- Calculate scroll ratio to show the last user question at top of viewport
-- For plain text: uses character position for accuracy
-- For markdown: uses line-based calculation (character positions don't match rendered content)
function ChatGPTViewer:calculateLastQuestionRatio()
  if not self.text then return 0 end

  -- Find all "▶ User:" markers in the display text
  local user_marker = "▶ User:"
  local last_pos = nil
  local search_start = 1

  while true do
    local pos = self.text:find(user_marker, search_start, true)  -- plain text search
    if pos then
      last_pos = pos
      search_start = pos + 1
    else
      break
    end
  end

  -- If no user marker found or at the start, no scrolling needed
  if not last_pos or last_pos <= 1 then return 0 end

  -- For markdown mode, use line-based calculation
  -- Character positions don't match rendered positions (tables, formatting expand)
  if self.render_markdown then
    -- Count total lines and lines before last user marker
    local lines_before = 0
    local total_lines = 0
    local pos = 1
    while pos <= #self.text do
      local nl = self.text:find("\n", pos, true)
      if nl then
        total_lines = total_lines + 1
        if nl < last_pos then
          lines_before = lines_before + 1
        end
        pos = nl + 1
      else
        total_lines = total_lines + 1
        break
      end
    end

    if total_lines <= 1 then return 0 end
    local ratio = lines_before / total_lines
    return math.max(0, math.min(ratio, 1))
  else
    -- For plain text, character position is accurate
    local total_len = #self.text
    local ratio = (last_pos - 1) / total_len
    return math.max(0, math.min(ratio, 1))
  end
end

function ChatGPTViewer:onShow()
  local parent = self._vocabulary_parent
  local ownership = package.loaded.kindle_dialog_ownership
  if ownership and getmetatable(parent) == ChatGPTViewer and UIManager:isWidgetShown(parent) then
    ownership.track(parent, self)
  end
  UIManager:setDirty(self, function()
    return "ui", self.frame.dimen
  end)

  -- Schedule scroll after widget renders
  if self.scroll_to_last_question then
    UIManager:scheduleIn(0.1, function()
      if self.scroll_text_w then
        local ratio = self:calculateLastQuestionRatio()
        if self.scroll_text_w.scrollToRatio then
          self.scroll_text_w:scrollToRatio(ratio)
        elseif self.scroll_text_w.scrollToBottom and ratio >= 0.9 then
          self.scroll_text_w:scrollToBottom()
        end
      end
    end)
  elseif self.scroll_to_bottom then
    UIManager:scheduleIn(0.1, function()
      if self.scroll_text_w then
        if self.render_markdown then
          self.scroll_text_w:scrollToRatio(1)
        else
          self.scroll_text_w:scrollToBottom()
        end
      end
    end)
  end

  return true
end

function ChatGPTViewer:getSentBookTextTouchArea()
  local titlebar = self._titlebar
  local left, right = titlebar.left_button.dimen, titlebar.right_button.dimen
  if left.x > right.x then left, right = right, left end
  local x = left.x + left.w
  return Geom:new{ x = x, y = titlebar.dimen.y, w = right.x - x, h = titlebar:getHeight() }
end

function ChatGPTViewer:onTapClose(arg, ges_ev)
  if ges_ev.pos:notIntersectWith(self.frame.dimen) then
    self:onClose()
  elseif self._show_sent_book_text and ges_ev.pos:intersectWith(self:getSentBookTextTouchArea()) then
    self:showSentBookText()
  end
  return true
end

function ChatGPTViewer:onMultiSwipe(arg, ges_ev)
  -- For consistency with other fullscreen widgets where swipe south can't be
  -- used to close and where we then allow any multiswipe to close, allow any
  -- multiswipe to close this widget too.
  self:onClose()
  return true
end

function ChatGPTViewer:expandToFullView()
  -- Regenerate text from message history with prefixes (compact_view=false)
  -- This is needed because the original text was generated without prefixes
  local expanded_text = self.text
  local expanded_config = nil  -- Will hold config with compact_view=false
  if self.configuration then
    -- Create a config copy with compact_view=false to regenerate with prefixes
    expanded_config = {}
    for k, v in pairs(self.configuration) do
      if type(v) == "table" then
        expanded_config[k] = {}
        for k2, v2 in pairs(v) do
          expanded_config[k][k2] = v2
        end
      else
        expanded_config[k] = v
      end
    end
    -- Reset ALL compact-mode settings so expanded view works correctly
    if expanded_config.features then
      expanded_config.features.compact_view = false
      expanded_config.features.dictionary_view = false
      expanded_config.features.minimal_buttons = false
      expanded_config.features.translate_view = false
      expanded_config.features.simple_view = false
      expanded_config.features.translate_hide_quote = false
      expanded_config.features.hide_highlighted_text = false
      expanded_config.features._assistant_passage_preview = self.original_highlighted_text
        and self.original_highlighted_text ~= ""
      expanded_config.features.response_language = expanded_config.features.response_language
        or expanded_config.features.dictionary_language
      -- Reset streaming to use large dialog (user's default setting)
      -- This is critical for replies after expand to use the full streaming dialog
      expanded_config.features.large_stream_dialog = true
      -- Remove __SKIP__ storage_key so expanded chats become saveable
      -- Dictionary/translate chats with "Don't Save" can be saved after expanding
      if expanded_config.features.storage_key == "__SKIP__" then
        expanded_config.features.storage_key = nil
        -- Mark as expanded from skip so save button shows "Save" (not "Autosaved")
        -- until the user explicitly saves or a reply triggers auto-save
        expanded_config.features.expanded_from_skip = true
      end
      -- Enable debug display after expand (follows global setting)
      -- Compact view hides debug, but expanded view can show it
    end
    -- Regenerate text with prefixes
    if self._message_history then
      expanded_text = self._message_history:createResultText(self.original_highlighted_text, expanded_config)
    end
  end

  -- Collect current state
  -- Use expanded_config (with compact_view=false) so debug toggle and other features work correctly
  local config_for_full_view = expanded_config or self.configuration

  -- Get the message history - could be stored as _message_history or original_history
  local message_history = self._message_history or self.original_history

  local current_state = {
    text = expanded_text,  -- Use regenerated text with prefixes
    title = _("Chat"),
    title_multilines = self.title_multilines,
    title_shrink_font_to_fit = self.title_shrink_font_to_fit,
    _display_override = self._display_override,
    reply_draft = self.reply_draft,
    -- CRITICAL: Set BOTH property names for compatibility
    -- _message_history is used by expandToFullView for text regeneration
    -- original_history is used by toggleDebugDisplay, toggleHighlightVisibility, and other features
    _message_history = message_history,
    original_history = message_history,
    original_highlighted_text = self.original_highlighted_text,
    _vocabulary_entry = self._vocabulary_entry,
    _vocabulary_parent = self._vocabulary_parent,
    _ui = self._ui,
    _plugin = self._plugin,
    configuration = config_for_full_view,
    onAskQuestion = self.onAskQuestion,
    save_callback = self.save_callback,
    export_callback = self.export_callback,
    tag_callback = self.tag_callback,
    pin_callback = self.pin_callback,
    star_callback = self.star_callback,
    get_pin_state = self.get_pin_state,
    get_star_state = self.get_star_state,
    close_callback = self.close_callback,
    add_default_buttons = true,
    render_markdown = self.render_markdown,
    markdown_font_size = self.markdown_font_size,
    text_align = self.text_align,
    show_debug_in_chat = self.show_debug_in_chat,
    hide_highlighted_text = false,  -- Show highlighted text in full view
    _recreate_func = self._recreate_func,
    settings_callback = self.settings_callback,
    update_debug_callback = self.update_debug_callback,
    selection_data = self.selection_data,  -- Preserve for "Save to Note" feature
    -- Explicitly disable compact/dictionary modes
    compact_view = false,
    dictionary_view = false,
    minimal_buttons = false,
  }

  local full_viewer = ChatGPTViewer:new(current_state)
  -- Close and show in the same repaint so the book never appears between viewers.
  UIManager:close(self)
  _G.ActiveChatViewer = full_viewer
  UIManager:show(full_viewer)
end

function ChatGPTViewer:expandToDictionaryView()
  -- Expand compact view to full-size dictionary view (same buttons, bigger window)
  -- No text regeneration needed — both views hide prefixes
  local dict_config = nil
  if self.configuration then
    dict_config = {}
    for k, v in pairs(self.configuration) do
      if type(v) == "table" then
        dict_config[k] = {}
        for k2, v2 in pairs(v) do
          dict_config[k][k2] = v2
        end
      else
        dict_config[k] = v
      end
    end
    if dict_config.features then
      dict_config.features.compact_view = false
      dict_config.features.dictionary_view = true
      dict_config.features.minimal_buttons = true
      -- Full-size window uses large streaming dialog for re-runs
      dict_config.features.large_stream_dialog = true
    end
  end

  local config_for_dict_view = dict_config or self.configuration
  local message_history = self._message_history or self.original_history

  local current_state = {
    text = self.text,  -- Same text, no regeneration needed
    title = self.title,
    _display_override = self._display_override,
    title_multilines = self.title_multilines,
    title_shrink_font_to_fit = self.title_shrink_font_to_fit,
    _message_history = message_history,
    original_history = message_history,
    original_highlighted_text = self.original_highlighted_text,
    _ui = self._ui,
    _plugin = self._plugin,
    _vocabulary_entry = self._vocabulary_entry,
    _vocabulary_parent = self._vocabulary_parent,
    configuration = config_for_dict_view,
    onAskQuestion = self.onAskQuestion,
    save_callback = self.save_callback,
    export_callback = self.export_callback,
    tag_callback = self.tag_callback,
    pin_callback = self.pin_callback,
    star_callback = self.star_callback,
    get_pin_state = self.get_pin_state,
    get_star_state = self.get_star_state,
    close_callback = self.close_callback,
    add_default_buttons = true,
    render_markdown = self.render_markdown,
    markdown_font_size = self.markdown_font_size,
    text_align = self.text_align,
    show_debug_in_chat = self.show_debug_in_chat,
    hide_highlighted_text = self.hide_highlighted_text,
    _recreate_func = self._recreate_func,
    settings_callback = self.settings_callback,
    update_debug_callback = self.update_debug_callback,
    selection_data = self.selection_data,
    compact_view = false,
    dictionary_view = true,
    minimal_buttons = true,
  }

  local scroll_ratio = self:captureState().scroll_ratio
  local dict_viewer = ChatGPTViewer:new(current_state)
  UIManager:close(self)
  _G.ActiveChatViewer = dict_viewer
  UIManager:show(dict_viewer)
  dict_viewer:restoreScrollPosition(scroll_ratio, "ui")
end

function ChatGPTViewer:onClose()
  UIManager:close(self)
  if self.close_callback then
    self.close_callback()
  end
  return true
end

function ChatGPTViewer:onSwipe(arg, ges)
  if ges.pos:intersectWith(self.textw.dimen) then
    local direction = BD.flipDirectionIfMirroredUILayout(ges.direction)
    if direction == "west" then
      self.scroll_text_w:scrollText(1)
      return true
    elseif direction == "east" then
      self.scroll_text_w:scrollText(-1)
      return true
    else
      -- trigger a full-screen HQ flashing refresh
      UIManager:setDirty(nil, "full")
      -- a long diagonal swipe may also be used for taking a screenshot,
      -- so let it propagate
      return false
    end
  end
  -- Let our MovableContainer handle swipe outside of text
  return self.movable:onMovableSwipe(arg, ges)
end

-- The following handlers are similar to the ones in DictQuickLookup:
-- we just forward to our MoveableContainer the events that our
-- TextBoxWidget has not handled with text selection.
function ChatGPTViewer:onHoldStartText(_, ges)
  -- Forward Hold events not processed by TextBoxWidget event handler
  -- to our MovableContainer
  return self.movable:onMovableHold(_, ges)
end

function ChatGPTViewer:onHoldPanText(_, ges)
  -- Forward Hold events not processed by TextBoxWidget event handler
  -- to our MovableContainer
  -- We only forward it if we did forward the Touch
  if self.movable._touch_pre_pan_was_inside then
    return self.movable:onMovableHoldPan(arg, ges)
  end
end

function ChatGPTViewer:onHoldReleaseText(_, ges)
  -- Forward Hold events not processed by TextBoxWidget event handler
  -- to our MovableContainer
  return self.movable:onMovableHoldRelease(_, ges)
end

-- These 3 event processors are just used to forward these events
-- to our MovableContainer, under certain conditions, to avoid
-- unwanted moves of the window while we are selecting text in
-- the definition widget.
function ChatGPTViewer:onForwardingTouch(arg, ges)
  -- This Touch may be used as the Hold we don't get (for example,
  -- when we start our Hold on the bottom buttons)
  if not ges.pos:intersectWith(self.textw.dimen) then
    return self.movable:onMovableTouch(arg, ges)
  else
    -- Ensure this is unset, so we can use it to not forward HoldPan
    self.movable._touch_pre_pan_was_inside = false
  end
end

function ChatGPTViewer:onForwardingPan(arg, ges)
  -- We only forward it if we did forward the Touch or are currently moving
  if self.movable._touch_pre_pan_was_inside or self.movable._moving then
    return self.movable:onMovablePan(arg, ges)
  end
end

function ChatGPTViewer:onForwardingPanRelease(arg, ges)
  -- We can forward onMovablePanRelease() does enough checks
  return self.movable:onMovablePanRelease(arg, ges)
end

function ChatGPTViewer:handleTextSelection(text, hold_duration, start_idx, end_idx, to_source_index_func)
  if self.text_selection_callback then
    self.text_selection_callback(text, hold_duration, start_idx, end_idx, to_source_index_func)
    return
  end

  -- Count words: 1 word → auto dictionary, 2+ → selection popup
  local word_count = 0
  if text then
    for _w in text:gmatch("%S+") do
      word_count = word_count + 1
      if word_count > 1 then break end  -- Early exit, only need to know if >1
    end
  end

  if word_count == 1 then
    -- Single word: auto dictionary lookup (fast path)
    local ui = self._ui or (self.configuration and self.configuration._rerun_ui)
    if ui and ui.dictionary then
      ui.dictionary:onLookupWord(text)
      self:clearTextHighlight()
      return
    end
  end

  -- 2+ words: show selection popup (all view modes)
  self:showTextSelectionPopup(text)
end

function ChatGPTViewer:showTextSelectionPopup(text)
  local ui = self._ui or (self.configuration and self.configuration._rerun_ui)
  local document_path = self.configuration and self.configuration.document_path
  local plugin = self._plugin
  local self_ref = self

  ChatGPTViewer.buildTextSelectionPopup(text, {
    ui = ui,
    plugin = plugin,
    document_path = document_path,
    configuration = self.configuration,
    append_to_notebook = function(selected_text)
      self_ref:appendSelectionToNotebook(selected_text)
    end,
    clear_highlight = function()
      self_ref:clearTextHighlight()
    end,
  })
end

ChatGPTViewer.clearTextHighlight = clearTextHighlight

--- Shared text selection popup builder. Used by ChatGPTViewer and X-Ray browser.
--- @param text string Selected text
--- @param opts table Options: ui, plugin, document_path, configuration, append_to_notebook, clear_highlight
function ChatGPTViewer.buildTextSelectionPopup(text, opts)
  local ui = opts.ui
  local plugin = opts.plugin
  local document_path = opts.document_path
  local clear_highlight = opts.clear_highlight

  local flat_buttons = {}
  local dialog_ref = {}

  local function close_and_clear()
    if dialog_ref.dialog then
      UIManager:close(dialog_ref.dialog)
    end
    if clear_highlight then clear_highlight() end
  end

  -- Copy
  table.insert(flat_buttons, {
    text = _("Copy"),
    callback = function()
      close_and_clear()
      if Device:hasClipboard() then
        Device.input.setClipboardText(text)
        UIManager:show(Notification:new{
          text = _("Copied to clipboard."),
        })
      end
    end,
  })

  -- Dictionary
  if ui and ui.dictionary then
    table.insert(flat_buttons, {
      text = _("Dictionary"),
      callback = function()
        close_and_clear()
        ui.dictionary:onLookupWord(text)
      end,
    })
  end

  -- Translate
  if plugin and ui then
    table.insert(flat_buttons, {
      text = _("Translate"),
      callback = function()
        close_and_clear()
        local Actions = require("prompts/actions")
        local Dialogs = require("koassistant_dialogs")
        local action = Actions.getById("translate")
        if action then
          Dialogs.executeDirectAction(ui, action, text, opts.configuration, plugin)
        end
      end,
    })
  end

  -- Add to Notebook (book chats only, when notebook path is valid)
  if opts.append_to_notebook and document_path
      and document_path ~= "__GENERAL_CHATS__"
      and document_path ~= "__MULTI_BOOK_CHATS__" then
    local Notebook = require("koassistant_notebook")
    if Notebook.getPath(document_path) then
      table.insert(flat_buttons, {
        text = _("Add to Notebook"),
        callback = function()
          close_and_clear()
          opts.append_to_notebook(text)
        end,
      })
    end
  end

  -- Arrange in 2-column grid
  local buttons = {}
  for i = 1, #flat_buttons, 2 do
    if flat_buttons[i + 1] then
      table.insert(buttons, { flat_buttons[i], flat_buttons[i + 1] })
    else
      table.insert(buttons, { flat_buttons[i] })
    end
  end

  dialog_ref.dialog = ButtonDialog:new{
    buttons = buttons,
    dismissable = true,
    tap_close_callback = clear_highlight,
  }
  UIManager:show(dialog_ref.dialog)
end

function ChatGPTViewer:appendSelectionToNotebook(text)
  local Notebook = require("koassistant_notebook")
  local document_path = self.configuration and self.configuration.document_path
  local notebook_path = Notebook.getPath(document_path)

  if not notebook_path then
    UIManager:show(InfoMessage:new{
      text = Notebook.getPathError(document_path),
      timeout = 4,
    })
    return
  end

  -- Auto-create notebook if needed
  if not Notebook.exists(document_path) then
    local ok, err = Notebook.create(document_path)
    if not ok then
      UIManager:show(Notification:new{
        text = _("Failed to create notebook: ") .. (err or ""),
        timeout = 3,
      })
      return
    end
    -- Re-resolve path after creation (vault mode may generate filename)
    notebook_path = Notebook.getPath(document_path)
    if not notebook_path then return end
  end

  local file = io.open(notebook_path, "a")
  if not file then
    UIManager:show(Notification:new{
      text = _("Failed to open notebook"),
      timeout = 3,
    })
    return
  end

  local date_str = os.date("%Y-%m-%d %H:%M")
  file:write("\n---\n\n*Note (" .. date_str .. "):*\n\n" .. text .. "\n")
  file:close()

  -- Update index
  local stats = Notebook.getStats(document_path)
  if stats then
    local index = G_reader_settings:readSetting("koassistant_notebook_index", {})
    index[document_path] = stats
    G_reader_settings:saveSetting("koassistant_notebook_index", index)
    G_reader_settings:flush()
  end

  UIManager:show(Notification:new{
    text = _("Added to notebook"),
    timeout = 2,
  })
end

function ChatGPTViewer:update(new_text, scroll_to_bottom)
  self.text = new_text
  
  -- Default to true for backward compatibility
  if scroll_to_bottom == nil then
    scroll_to_bottom = true
  end
  
  if self.render_markdown then
    -- Convert Markdown to HTML and update the ScrollHtmlWidget
    -- 1. Auto-linkify plain URLs, 2. Escape non-link brackets, 3. Convert tables
    local html_body, err = renderMarkdown(new_text)
    if err then
      logger.warn("ChatGPTViewer: could not generate HTML", err)
      html_body = "<pre>" .. util.htmlEscape(new_text or "Missing text.") .. "</pre>"
    end
    -- For dictionary popup with RTL language, use "starts with RTL" detection
    local dict_lang = self.configuration and self.configuration.features
        and self.configuration.features.dictionary_language
    local bidi_opts = { use_starts_with_rtl = (self.compact_view or self.dictionary_view) and Languages.isRTL(dict_lang) }
    html_body = addHtmlBidiAttributes(html_body, bidi_opts)

    -- Recreate the ScrollHtmlWidget with new content
    self.scroll_text_w = ScrollHtmlWidget:new {
      html_body = html_body,
      css = getViewerCSS(self.text_align),
      default_font_size = Screen:scaleBySize(self.markdown_font_size),
      width = self.width - 2 * self.text_padding - 2 * self.text_margin,
      height = self.textw:getSize().h - 2 * self.text_padding - 2 * self.text_margin,
      dialog = self,
      highlight_text_selection = true,
      html_link_tapped_callback = handleLinkTap,
    }
    
    -- Update the frame container with the new scroll widget
    self.textw:clear()
    self.textw[1] = self.scroll_text_w

    -- Only scroll to bottom if requested
    if scroll_to_bottom then
      UIManager:scheduleIn(0.1, function()
        if self.scroll_text_w then
          self.scroll_text_w:scrollToRatio(1)
        end
      end)
    end
  else
    -- For plain text, optionally strip markdown and recreate widget
    local display_text = self._display_override == nil and self.strip_markdown_in_text_mode
        and stripMarkdown(new_text, self.para_direction_rtl) or new_text
    -- Fix BiDi issues for RTL dictionary compact view
    if (self.compact_view or self.dictionary_view) and self.para_direction_rtl then
      display_text = fixIPABidi(display_text)
    end
    self.scroll_text_w = ScrollTextWidget:new {
      text = display_text,
      face = self.text_face,
      fgcolor = self.fgcolor,
      line_height = 0.2,  -- Denser than default 0.3 to match markdown view
      width = self.width - 2 * self.text_padding - 2 * self.text_margin,
      height = self.textw:getSize().h - 2 * self.text_padding - 2 * self.text_margin,
      dialog = self,
      alignment = self.alignment,
      justified = self.justified,
      lang = self.lang,
      para_direction_rtl = self.para_direction_rtl,
      auto_para_direction = self.auto_para_direction,
      alignment_strict = self.alignment_strict,
      scroll_callback = self._buttons_scroll_callback,
      highlight_text_selection = true,
    }

    -- Update the frame container with the new scroll widget
    self.textw:clear()
    self.textw[1] = self.scroll_text_w

    -- Only scroll to bottom if requested
    if scroll_to_bottom then
      UIManager:scheduleIn(0.1, function()
        if self.scroll_text_w and type(self.scroll_text_w.scrollToBottom) == "function" then
          self.scroll_text_w:scrollToBottom()
        end
      end)
    end
  end

  UIManager:setDirty(self, function()
    return "ui", self.frame.dimen
  end)
end

-- Add method to update the title
function ChatGPTViewer:setTitle(new_title)
  self.title = new_title
  -- Update the titlebar title - need to find it first
  if self.movable and self.movable.vertical_group then
    local vg = self.movable.vertical_group
    for _idx, widget in ipairs(vg) do
      if widget.title_bar and widget.title_bar.setTitle then
        widget.title_bar:setTitle(new_title)
        UIManager:setDirty(self, function()
          return "ui", widget.title_bar.dimen
        end)
        break
      end
    end
  end
  -- Call update_title_callback if provided
  if self.update_title_callback then
    self.update_title_callback(self)
  end
end

function ChatGPTViewer:resetLayout()
  -- Implementation of resetLayout method
end

function ChatGPTViewer:toggleMarkdown()
  local bar = self.scroll_text_w and self.scroll_text_w.v_scroll_bar
  local scroll_ratio = 0
  if bar and bar.low > 0 then
    scroll_ratio = bar.high == 1 and 1 or (bar.low + bar.high) / 2
  end
  self.render_markdown = not self.render_markdown

  -- A display change belongs to this viewer and its recreation.
  self._display_override = self.render_markdown

  -- Rebuild the scroll widget with new rendering mode
  local textw_height = self.textw:getSize().h
  
  -- Check if RTL dictionary popup for IPA fix
  local dict_lang = self.configuration and self.configuration.features
      and self.configuration.features.dictionary_language
  local needs_rtl_fix = (self.compact_view or self.dictionary_view) and Languages.isRTL(dict_lang)

  if self.render_markdown then
    -- Convert to markdown
    -- 1. Auto-linkify plain URLs, 2. Escape non-link brackets, 3. Convert tables
    local source_text = self.text
    -- Fix IPA BiDi issues before HTML conversion when RTL dictionary language
    if needs_rtl_fix then
      source_text = fixIPABidi(source_text)
    end
    local html_body, err = renderMarkdown(source_text)
    if err then
      logger.warn("ChatGPTViewer: could not generate HTML", err)
      html_body = "<pre>" .. util.htmlEscape(self.text or "Missing text.") .. "</pre>"
    end
    -- For dictionary popup with RTL language, use "starts with RTL" detection
    local bidi_opts = { use_starts_with_rtl = needs_rtl_fix }
    html_body = addHtmlBidiAttributes(html_body, bidi_opts)
    self.scroll_text_w = ScrollHtmlWidget:new {
      html_body = html_body,
      css = getViewerCSS(self.text_align),
      default_font_size = Screen:scaleBySize(self.markdown_font_size),
      width = self.width - 2 * self.text_padding - 2 * self.text_margin,
      height = textw_height - 2 * self.text_padding - 2 * self.text_margin,
      dialog = self,
      highlight_text_selection = true,
      html_link_tapped_callback = handleLinkTap,
    }
  else
    -- Convert to plain text with optional markdown stripping
    local display_text = self._display_override == nil and self.strip_markdown_in_text_mode
        and stripMarkdown(self.text, self.para_direction_rtl) or self.text
    -- Fix IPA BiDi issues when RTL dictionary language
    if needs_rtl_fix then
      display_text = fixIPABidi(display_text)
    end
    self.scroll_text_w = ScrollTextWidget:new {
      text = display_text,
      face = self.text_face,
      fgcolor = self.fgcolor,
      line_height = 0.2,  -- Denser than default 0.3 to match markdown view
      width = self.width - 2 * self.text_padding - 2 * self.text_margin,
      height = textw_height - 2 * self.text_padding - 2 * self.text_margin,
      dialog = self,
      alignment = self.alignment,
      justified = self.justified,
      lang = self.lang,
      para_direction_rtl = self.para_direction_rtl,
      auto_para_direction = self.auto_para_direction,
      alignment_strict = self.alignment_strict,
      scroll_callback = self._buttons_scroll_callback,
      highlight_text_selection = true,
    }
  end

  -- Update the frame container
  self.textw:clear()
  self.textw[1] = self.scroll_text_w
  self:bindAnswerNavigation()

  -- Update button text (force re-init to handle truncation avoidance)
  local button = self.button_table:getButtonById("toggle_markdown")
  if button then
    button.did_truncation_tweaks = true  -- Force full re-init with truncation check
    button:setText(self.render_markdown and "MD ON" or "TXT ON", button.width)
  end

  self:restoreScrollPosition(scroll_ratio)
  UIManager:setDirty(self, function()
    return "ui", self.frame.dimen
  end)
end

function ChatGPTViewer:copyResponse()
  local history = self._message_history or self.original_history
  local messages = history and history:getMessages() or {}
  for i = #messages, 1, -1 do
    local message = messages[i]
    if message.role == "assistant" and type(message.content) == "string" then
      Device.input.setClipboardText(message.content)
      UIManager:show(Notification:new{ text = _("Copied"), timeout = 2 })
      return
    end
  end
end

function ChatGPTViewer:hasBookNoteAnchor()
  local selection = self.selection_data
  if not selection or selection.pos0 == nil or selection.pos1 == nil then return false end
  local reader = require("apps/reader/readerui").instance
  local path = self.configuration and self.configuration.document_path
  return path and reader and reader.document and reader.document.file == path and reader.highlight ~= nil
end

function ChatGPTViewer:getSaveDestinations()
  local buttons = {}
  if self:hasBookNoteAnchor() then
    buttons[#buttons + 1] = {
      text = _("Book note"),
      id = "book_note",
      opens_submenu = true,
      callback = function(anchor, parent) self:saveToNote(anchor, parent) end,
    }
  end
  local notebook = self:getNotebookAction()
  if notebook.enabled then buttons[#buttons + 1] = notebook end
  if self.save_callback then
    buttons[#buttons + 1] = { text = _("Chat History"), id = "save_chat", callback = function() self.save_callback(self) end }
  end
  return buttons
end

function ChatGPTViewer:saveToNote(anchor, parent)
  -- Save AI response as a note on the highlighted text
  if not self.selection_data then
    UIManager:show(Notification:new{
      text = _("No highlight selection data available"),
      timeout = 2,
    })
    return
  end

  -- Get ReaderUI instance
  local ReaderUI = require("apps/reader/readerui")
  local reader_ui = ReaderUI.instance
  if not reader_ui or not reader_ui.document or not reader_ui.highlight then
    UIManager:show(Notification:new{
      text = _("No document open"),
      timeout = 2,
    })
    return
  end

  local document = reader_ui.document
  local document_path = self.configuration and self.configuration.document_path
  local function hasOriginalDocument()
    if ReaderUI.instance == reader_ui and reader_ui.document == document
        and (not document_path or document.file == document_path) then
      return true
    end
    UIManager:show(Notification:new{
      text = _("The original book is no longer open"),
      timeout = 2,
    })
  end
  if not hasOriginalDocument() then return end

  local history = self._message_history or self.original_history
  if not history then
    UIManager:show(Notification:new{
      text = _("No response to save"),
      timeout = 2,
    })
    return
  end

  -- Get note content based on settings
  local features = self.configuration and self.configuration.features or {}
  local content
  if features.minimal_buttons then
    -- Dictionary/compact view: use dictionary-specific setting
    content = features.dictionary_note_content or "response"
    if content == "global" then
      content = features.note_content or "qa"
    end
  elseif self.translate_view then
    content = features.translate_note_content or "response"
    if content == "global" then
      content = features.note_content or "qa"
    end
  else
    content = features.note_content or "qa"
  end
  local style = features.export_style or "markdown"

  -- For dictionary/compact view: DON'T extend to sentence (word-only highlight)
  -- For translate/highlight: extend to sentence (existing behavior)
  local extend_to_sentence = not features.minimal_buttons

  -- Helper to perform the save
  local function doSave(selected_content)
    if not hasOriginalDocument() then return end
    local Export = require("koassistant_export")
    local book_metadata = features.book_metadata
    local books_info = features.is_multi_book_context and features.books_info or nil
    local data = Export.fromHistory(history, self.original_highlighted_text, book_metadata, books_info)
    local note_text = Export.format(data, selected_content, style)

    if note_text == "" then
      UIManager:show(Notification:new{
        text = _("No response to save"),
        timeout = 2,
      })
      return
    end

    -- Close translate view before opening note editor (so note editor appears on top of book)
    local owner = self
    if self.translate_view then
      UIManager:close(self)
      owner = reader_ui
    end

    local highlight = reader_ui.highlight
    local ok, index
    if highlight.saveBookNote then
      ok, index = pcall(highlight.saveBookNote, highlight, self.selection_data, extend_to_sentence)
    else
      local previous = highlight.selected_text
      highlight.selected_text = self.selection_data
      ok, index = pcall(highlight.saveHighlight, highlight, extend_to_sentence)
      highlight.selected_text = previous
    end
    if ok and index then
      highlight:editNote(index, true, note_text, owner)
    else
      if not ok then logger.warn("KOAssistant: failed to create book note", index) end
      UIManager:show(Notification:new{ text = _("Could not create the book note"), timeout = 2 })
    end
  end

  if content == "ask" then
    showContentPicker(self, anchor or "save_to_note", _("Note Content"), self.translate_view, doSave, parent)
  else
    ActionMenu.close(self)
    doSave(content)
  end
end

function ChatGPTViewer:getNotebookAction()
  local Notebook = require("koassistant_notebook")
  local path = self.configuration and self.configuration.document_path
  local enabled = Notebook.getPath(path) ~= nil
  local expands = enabled and self._plugin and Notebook.exists(path)
  return {
    id = "save_to_notebook",
    text = expands and _("Notebook…") or _("Add to Notebook"),
    enabled = enabled,
    opens_submenu = expands == true,
    callback = function(anchor, parent) self:showNotebookPopup(anchor, parent) end,
  }
end

function ChatGPTViewer:showNotebookPopup(anchor, parent)
  local Notebook = require("koassistant_notebook")
  local document_path = self.configuration and self.configuration.document_path
  if not Notebook.getPath(document_path) then
    UIManager:show(InfoMessage:new{
      text = Notebook.getPathError(document_path),
      timeout = 4,
    })
    return
  end

  local buttons = {{
    id = "append_chat",
    text = _("Add Chat to Notebook"),
    callback = function() self:saveToNotebook() end,
  }}
  if self._plugin and Notebook.exists(document_path) then
    buttons[#buttons + 1] = {
      id = "view_notebook",
      text = _("View Notebook"),
      callback = function() self._plugin:openNotebookForFile(document_path, false, self) end,
    }
    buttons[#buttons + 1] = {
      id = "edit_notebook",
      text = _("Edit Notebook"),
      callback = function() self._plugin:openNotebookForFile(document_path, true, self) end,
    }
  end
  local action = ActionGrid.actionOrMenu(buttons, {
    callback = function() self:showShortMenu(anchor, _("Notebook"), buttons, false, parent) end,
  })
  if #buttons == 1 then ActionMenu.close(self) end
  action.callback()
end

function ChatGPTViewer:saveToNotebook()
  -- Save chat to per-book notebook file
  local Notebook = require("koassistant_notebook")
  local document_path = self.configuration and self.configuration.document_path

  -- Centralized path check (handles general/multi-book, custom-without-path, etc.)
  if not Notebook.getPath(document_path) then
    UIManager:show(InfoMessage:new{
      text = Notebook.getPathError(document_path),
      timeout = 4,
    })
    return
  end

  local history = self._message_history or self.original_history
  if not history then
    UIManager:show(Notification:new{
      text = _("No response to save"),
      timeout = 2,
    })
    return
  end

  -- Get ReaderUI for page info
  local ReaderUI = require("apps/reader/readerui")
  local reader_ui = ReaderUI.instance

  -- Get content format setting (default: qa)
  local features = self.configuration and self.configuration.features or {}
  local content_format = features.notebook_content_format or "qa"

  -- Save to notebook
  local model_name = self.configuration and self.configuration.model
  local ok, err = Notebook.saveChat(document_path, history, self.original_highlighted_text, reader_ui, content_format, model_name)

  if ok then
    -- Update notebook index directly (same as main.lua:updateNotebookIndex)
    local stats = Notebook.getStats(document_path)
    if stats then
      local index = G_reader_settings:readSetting("koassistant_notebook_index", {})
      index[document_path] = stats
      G_reader_settings:saveSetting("koassistant_notebook_index", index)
      G_reader_settings:flush()
    end

    local save = self.button_table and self.button_table:getButtonById("save_destinations")
    if save then
      local destinations = self:getSaveDestinations()
      if #destinations == 1 then
        save:setText(destinations[1].text, save.width)
        UIManager:setDirty(self, "ui", save.dimen)
      end
    end
    UIManager:show(Notification:new{
      text = _("Saved to notebook"),
      timeout = 2,
    })
  else
    UIManager:show(Notification:new{
      text = _("Failed to save: ") .. (err or "unknown error"),
      timeout = 3,
    })
  end
end

function ChatGPTViewer:showRegenerateFreshDialog()
  -- Show confirmation dialog for clearing cache and regenerating from scratch
  local history = self._message_history or self.original_history
  if not history or not history.cache_action_id then
    UIManager:show(Notification:new{
      text = _("No cached action to clear"),
      timeout = 2,
    })
    return
  end

  local document_path = self.configuration and self.configuration.document_path
  if not document_path or document_path == "__GENERAL_CHATS__" or document_path == "__MULTI_BOOK_CHATS__" then
    UIManager:show(Notification:new{
      text = _("Cache only applies to book actions"),
      timeout = 2,
    })
    return
  end

  local action_id = history.cache_action_id
  local cached_progress = history.cached_progress or "?"

  local ButtonDialog = require("ui/widget/buttondialog")
  local dialog
  dialog = ButtonDialog:new{
    title = _("Regenerate Fresh"),
    text = T(_("This response was updated from a cached analysis at %1.\n\nClearing the cache will extract and send all book text again on next run, which uses more tokens.\n\nClear cache for this action?"), cached_progress),
    buttons = {
      {
        {
          text = _("Cancel"),
          callback = function()
            UIManager:close(dialog)
          end,
        },
        {
          text = _("Clear & Close"),
          callback = function()
            UIManager:close(dialog)
            -- Clear the cache for this action
            local ok, ActionCache = pcall(require, "koassistant_action_cache")
            if ok and ActionCache then
              local success = ActionCache.clear(document_path, action_id)
              if success then
                UIManager:show(Notification:new{
                  text = _("Cache cleared. Run the action again for fresh analysis."),
                  timeout = 3,
                })
                -- Close the viewer
                self:onClose()
              else
                UIManager:show(Notification:new{
                  text = _("Failed to clear cache"),
                  timeout = 2,
                })
              end
            else
              UIManager:show(Notification:new{
                text = _("Cache module not available"),
                timeout = 2,
              })
            end
          end,
        },
      },
    },
  }
  UIManager:show(dialog)
end

function ChatGPTViewer:showExportDialog(anchor, parent)
  -- Show export dialog with options to copy or save to file
  local history = self._message_history or self.original_history
  if not history then
    UIManager:show(Notification:new{
      text = _("No chat to export"),
      timeout = 2,
    })
    return
  end

  local features = self.configuration and self.configuration.features or {}
  local export_setting = features.export_content or "global"
  local content_setting = (export_setting == "global") and (features.copy_content or "full") or export_setting
  local style = features.export_style or "markdown"

  -- Get book title and chat title for filename
  -- For unsaved chats: use prompt_action as title, current time as timestamp
  -- Priority: book_metadata > configuration > document path extraction
  local book_title = nil
  if features.book_metadata and features.book_metadata.title then
    book_title = features.book_metadata.title
  elseif self.configuration and self.configuration.book_title then
    book_title = self.configuration.book_title
  elseif self.configuration and self.configuration.document_path then
    -- Extract filename from path as fallback
    book_title = self.configuration.document_path:match("([^/\\]+)$") or nil
    if book_title then
      book_title = book_title:gsub("%.[^.]+$", "")  -- Remove extension
    end
  end
  local chat_title = history.prompt_action or nil  -- Action name for unsaved chats
  -- For unsaved chats, timestamp will be nil (uses current time)

  local Export = require("koassistant_export")
  local highlighted_text = self.original_highlighted_text
  local export_book_metadata = features.book_metadata
  local export_books_info = features.is_multi_book_context and features.books_info or nil

  -- Determine chat type for subfolder routing
  local document_path = self.configuration and self.configuration.document_path
  local chat_type = "book"
  if features.is_multi_book_context then
    chat_type = "multi_book"
  elseif not document_path or document_path == "" or document_path == "__GENERAL_CHATS__" then
    chat_type = "general"
  end

  local ChatActions = require("koassistant_ui.chat_actions")
  local export_spec = { style = style, book_title = book_title, chat_title = chat_title, timestamp = history.created_at }
  local function doSave(selected_content, target_dir, skip_book_title)
    local data = Export.fromHistory(history, highlighted_text, export_book_metadata, export_books_info)
    local text = Export.format(data, selected_content, style)

    if not text or text == "" then
      UIManager:show(InfoMessage:new{
        text = _("No content to export"),
        timeout = 2,
      })
      return
    end

    ChatActions.saveExport(text, target_dir, export_spec, skip_book_title)
  end

  -- Save to file directly (no copy-or-save choice — Copy button handles clipboard)
  local function performSave(selected_content)
    local dir_option = features.export_save_directory or "book_folder"

    if dir_option == "ask" then
      ChatActions.chooseExportFolder(self, function(path)
        doSave(selected_content, path, false)
      end)
    else
      -- Use configured directory
      local target_dir, dir_err, skip_book_title = Export.getDirectory(features, document_path, chat_type)
      if not target_dir then
        UIManager:show(InfoMessage:new{
          text = T(_("Invalid export directory: %1"), dir_err or "Unknown error"),
          timeout = 3,
        })
        return
      end
      doSave(selected_content, target_dir, skip_book_title)
    end
  end

  if content_setting == "ask" then
    showContentPicker(self, anchor, _("Export Content"), self.translate_view, performSave, parent)
  else
    ActionMenu.close(self)
    performSave(content_setting)
  end
end

--- Export cached content to file (simple_view only)
-- Uses PathChooser to select directory, then saves with metadata header
function ChatGPTViewer:exportCacheContent()
  local metadata = self.cache_metadata
  if not metadata then
    UIManager:show(InfoMessage:new{
      text = _("No export metadata available."),
    })
    return
  end

  local Export = require("koassistant_export")
  local DataStorage = require("datastorage")

  -- Default path from main export settings
  local default_path
  local features = self.configuration and self.configuration.features or {}
  local dir_option = features.export_save_directory or "exports_folder"

  if dir_option == "custom" and features.export_custom_path and features.export_custom_path ~= "" then
    default_path = features.export_custom_path
  elseif dir_option == "exports_folder" or dir_option == "ask" then
    default_path = DataStorage:getDataDir() .. "/koassistant_exports"
  else
    default_path = DataStorage:getDataDir()
  end

  local content = self._cache_content or self.text
  ActionMenu.showPathChooser(self, {
    title = _("Select export folder"),
    path = default_path,
    show_hidden = false,
    onConfirm = function(selected_path)
      -- Generate filename
      local filename = Export.getCacheFilename(
        metadata.book_title,
        metadata.cache_type,
        metadata.timestamp
      )
      local filepath = selected_path .. "/" .. filename

      -- Format content with metadata
      -- Use _cache_content (original text without info header) to avoid duplicating metadata
      local formatted = Export.formatCacheContent(content, metadata, "markdown")

      -- Save to file
      local success, err = Export.saveToFile(formatted, filepath)
      if success then
        UIManager:show(Notification:new{
          text = T(_("Saved to %1"), filename),
          timeout = 3,
        })
      else
        UIManager:show(InfoMessage:new{
          text = T(_("Export failed: %1"), err or "unknown error"),
        })
      end
    end,
  })
end

function ChatGPTViewer:toggleTranslateQuoteVisibility()
  -- Toggle visibility of original text in translate view
  self.translate_hide_quote = not self.translate_hide_quote

  -- Update configuration
  if self.configuration.features then
    self.configuration.features.translate_hide_quote = self.translate_hide_quote
  end

  -- Rebuild the text using translate view formatting
  if self.original_history then
    self.text = self.original_history:createTranslateViewText(
      self.original_highlighted_text,
      self.translate_hide_quote
    )
  end

  -- Rebuild the scroll widget
  if self.render_markdown then
    local html_body, err = renderMarkdown(self.text)
    if err then
      logger.warn("ChatGPTViewer: could not generate HTML", err)
      html_body = "<pre>" .. util.htmlEscape(self.text or "Missing text.") .. "</pre>"
    end
    -- For dictionary popup with RTL language, use "starts with RTL" detection
    local dict_lang = self.configuration and self.configuration.features
        and self.configuration.features.dictionary_language
    local bidi_opts = { use_starts_with_rtl = (self.compact_view or self.dictionary_view) and Languages.isRTL(dict_lang) }
    html_body = addHtmlBidiAttributes(html_body, bidi_opts)
    self.scroll_text_w = ScrollHtmlWidget:new {
      html_body = html_body,
      css = getViewerCSS(self.text_align),
      default_font_size = Screen:scaleBySize(self.markdown_font_size),
      width = self.scroll_text_w.width,
      height = self.scroll_text_w.height,
      dialog = self,
      highlight_text_selection = true,
      html_link_tapped_callback = handleLinkTap,
    }
  else
    -- Plain text mode with optional markdown stripping
    local display_text = self._display_override == nil and self.strip_markdown_in_text_mode
        and stripMarkdown(self.text, self.para_direction_rtl) or self.text
    self.scroll_text_w = ScrollTextWidget:new {
      text = display_text,
      face = self.text_face,
      fgcolor = self.fgcolor,
      width = self.scroll_text_w.width,
      height = self.scroll_text_w.height,
      dialog = self,
      alignment = self.alignment,
      justified = self.justified,
      lang = self.lang,
      para_direction_rtl = self.para_direction_rtl,
      auto_para_direction = self.auto_para_direction,
      alignment_strict = self.alignment_strict,
      highlight_text_selection = true,
    }
  end

  -- Update the frame container
  self.textw:clear()
  self.textw[1] = self.scroll_text_w

  -- Refresh display
  UIManager:setDirty(self, function()
    return "ui", self.frame.dimen
  end)
end

function ChatGPTViewer:toggleDebugMode()
  -- Toggle debug display (not console logging - that's controlled separately in settings)
  self.show_debug_in_chat = not self.show_debug_in_chat

  -- Update configuration
  if self.configuration.features then
    self.configuration.features.show_debug_in_chat = self.show_debug_in_chat
  end

  -- Save display preference to settings
  if self.settings_callback then
    self.settings_callback("features.show_debug_in_chat", self.show_debug_in_chat)
  end

  -- If debug display was toggled and we have update_debug_callback, call it
  if self.update_debug_callback then
    self.update_debug_callback(self.show_debug_in_chat)
  end

  -- Rebuild the display with debug info shown/hidden
  if self.original_history then
    -- Create a temporary config with updated display setting
    local temp_config = {
      features = {
        show_debug_in_chat = self.show_debug_in_chat,
        debug_display_level = self.configuration.features and self.configuration.features.debug_display_level,
        hide_highlighted_text = self.configuration.features and self.configuration.features.hide_highlighted_text,
        hide_long_highlights = self.configuration.features and self.configuration.features.hide_long_highlights,
        long_highlight_threshold = self.configuration.features and self.configuration.features.long_highlight_threshold,
        is_file_browser_context = self.configuration.features and self.configuration.features.is_file_browser_context,
        is_book_context = self.configuration.features and self.configuration.features.is_book_context,
        is_multi_book_context = self.configuration.features and self.configuration.features.is_multi_book_context,
        selected_behavior = self.configuration.features and self.configuration.features.selected_behavior,
        selected_domain = self.configuration.features and self.configuration.features.selected_domain,
        show_reasoning_indicator = self.configuration.features and self.configuration.features.show_reasoning_indicator,
      },
      model = self.configuration.model,
      additional_parameters = self.configuration.additional_parameters,
      api_params = self.configuration.api_params,
      system = self.configuration.system,
    }

    -- Recreate the text with new display setting
    local new_text = self.original_history:createResultText(self.original_highlighted_text or "", temp_config)
    self:update(new_text, false)  -- false = don't scroll to bottom
  end

  -- Show notification
  UIManager:show(Notification:new{
    text = self.show_debug_in_chat and _("Showing debug info") or _("Debug info hidden"),
    timeout = 2,
  })

  -- Refresh display
  UIManager:setDirty(self, function()
    return "ui", self.frame.dimen
  end)
end

-- Show pin/star dialog popup
function ChatGPTViewer:showPinStarDialog(anchor, parent)
  -- Check current state
  local is_pinned = false
  if self.get_pin_state then
      is_pinned = self.get_pin_state()
  end
  local is_starred = false
  if self.get_star_state then
      is_starred = self.get_star_state()
  end

  local pin_text = is_pinned and _("Unpin Artifact") or _("Pin as Artifact")
  local star_text = is_starred
      and ("\u{2605} " .. _("Unstar Conversation"))
      or ("\u{2606} " .. _("Star Conversation"))

  self:showActionsMenu(anchor, {
    {{ id = "pin", text = pin_text, callback = function() self.pin_callback(self) end,
        enabled = self.pin_callback ~= nil }},
    {{ id = "star", text = star_text, callback = function() self.star_callback(self) end,
        enabled = self.star_callback ~= nil }},
  }, Screen:scaleBySize(256), nil, false, parent)
end

-- Toggle highlighted text visibility (session-only, does not persist)
function ChatGPTViewer:toggleHighlightVisibility()
  self.hide_highlighted_text = not self.hide_highlighted_text

  -- Rebuild display with updated visibility
  if self.original_history then
    -- Create a temporary config with updated display setting
    local temp_config = {
      features = {
        show_debug_in_chat = self.show_debug_in_chat,
        debug_display_level = self.configuration.features and self.configuration.features.debug_display_level,
        hide_highlighted_text = self.hide_highlighted_text,  -- Use toggled value
        hide_long_highlights = false,  -- Disable auto-hide when manually toggling
        long_highlight_threshold = self.configuration.features and self.configuration.features.long_highlight_threshold,
        is_file_browser_context = self.configuration.features and self.configuration.features.is_file_browser_context,
        is_book_context = self.configuration.features and self.configuration.features.is_book_context,
        is_multi_book_context = self.configuration.features and self.configuration.features.is_multi_book_context,
        selected_behavior = self.configuration.features and self.configuration.features.selected_behavior,
        selected_domain = self.configuration.features and self.configuration.features.selected_domain,
        show_reasoning_indicator = self.configuration.features and self.configuration.features.show_reasoning_indicator,
      },
      model = self.configuration.model,
      additional_parameters = self.configuration.additional_parameters,
      api_params = self.configuration.api_params,
      system = self.configuration.system,
    }

    -- Recreate the text with new display setting
    local new_text = self.original_history:createResultText(self.original_highlighted_text or "", temp_config)
    self:update(new_text, false)  -- false = don't scroll to bottom
  end

  -- Show notification
  UIManager:show(Notification:new{
    text = self.hide_highlighted_text and _("Quote hidden") or _("Quote shown"),
    timeout = 2,
  })

  -- Refresh display
  UIManager:setDirty(self, function()
    return "ui", self.frame.dimen
  end)
end

-- Check if there's any reasoning content available to view
function ChatGPTViewer:hasReasoningContent()
  if not self.original_history then
    return false
  end

  local entries = self.original_history:getReasoningEntries()
  return entries and #entries > 0
end

-- Show reasoning content in a viewer
function ChatGPTViewer:showReasoningViewer()
  if not self.original_history then
    UIManager:show(Notification:new{
      text = _("No conversation history available"),
      timeout = 2,
    })
    return
  end

  local entries = self.original_history:getReasoningEntries()
  if not entries or #entries == 0 then
    UIManager:show(Notification:new{
      text = _("No reasoning content available"),
      timeout = 2,
    })
    return
  end

  -- Build the content to display
  local content_parts = {}
  local has_viewable_content = false

  for idx, entry in ipairs(entries) do
    table.insert(content_parts, string.format("--- Response #%d ---\n", entry.msg_num))

    if entry.requested_only then
      -- OpenAI: reasoning was requested but not exposed
      local effort = entry.effort and (" (" .. entry.effort .. ")") or ""
      table.insert(content_parts, string.format("Reasoning was requested%s but OpenAI does not expose reasoning content.\n", effort))
    elseif entry.has_content then
      -- Full reasoning content available
      table.insert(content_parts, entry.reasoning .. "\n")
      has_viewable_content = true
    else
      -- Legacy: reasoning was detected but content not captured (old streaming format)
      table.insert(content_parts, "Reasoning/thinking was used but content was not captured.\n(This message is from an older chat - new chats capture reasoning content)\n")
    end

    table.insert(content_parts, "\n")
  end

  local title = has_viewable_content and _("AI Reasoning") or _("Reasoning Status")

  local viewer = TextViewer:new{
    title = title,
    text = table.concat(content_parts),
    width = self.width,
    height = self.height,
  }

  UIManager:show(viewer)
end

-- Internal function to handle rotation/resize recreation
-- Called by both onSetRotationMode and onScreenResize
function ChatGPTViewer:_handleScreenChange()
  if not self._recreate_func then
    return false
  end

  -- The upper result still needs this viewer as its return target.
  local active = _G.ActiveChatViewer
  local parent = active and active._vocabulary_parent
  while getmetatable(parent) == ChatGPTViewer do
    if parent == self then
      self._pending_screen_change = true
      return true
    end
    parent = parent._vocabulary_parent
  end

  -- Prevent double recreation if both events fire
  if self._recreating then
    return true
  end
  self._pending_screen_change = nil
  self._recreating = true

  -- Capture current state before closing
  local state = self:captureState()

  -- Keep the conversation owner while the window is off screen. A reply
  -- can complete before the new window is laid out.
  UIManager:close(self)
  UIManager:scheduleIn(0.2, function()
    self._recreate_func(state, self)
    self._recreating = nil
  end)

  return true
end

-- Handle screen rotation by recreating the viewer with new dimensions
-- This preserves state (text, scroll position, settings) across rotation
function ChatGPTViewer:onSetRotationMode(rotation)
  return self:_handleScreenChange()
end

-- Alternative handler for screen resize events (some KOReader builds use this)
function ChatGPTViewer:onScreenResize(dimen)
  return self:_handleScreenChange()
end

-- Capture current viewer state for restoration after recreation
function ChatGPTViewer:captureState()
  local bar = self.scroll_text_w and self.scroll_text_w.v_scroll_bar
  local scroll_ratio = bar and bar.low > 0 and (bar.low + bar.high) / 2 or 0
  local reply = self._reply_dialog
  local overlay = reply and reply._assistant_overlay
  local keyboard_visible = reply and reply:isKeyboardVisible()
  if overlay then keyboard_visible = overlay._assistant_keyboard_visible end
  local failure = self._visible_request_failure
  if failure and failure.partial then
    local low, high = self._request_failure_dialog.scroll_text_w.text_widget:getVisibleHeightRatios()
    failure.scroll_ratio = low > 0 and (high == 1 and 1 or (low + high) / 2) or nil
  end

  return {
    title = self.title,
    text = self.text,
    render_markdown = self.render_markdown,
    show_debug_in_chat = self.show_debug_in_chat,
    scroll_ratio = scroll_ratio,
    configuration = self.configuration,
    compact_view = self.compact_view,
    dictionary_view = self.dictionary_view,
    _vocabulary_entry = self._vocabulary_entry,
    _vocabulary_parent = self._vocabulary_parent,
    original_history = self.original_history,
    original_highlighted_text = self.original_highlighted_text,
    assistant_turn_count = self._message_history and self._message_history:getAssistantTurnCount(),
    hide_highlighted_text = self.hide_highlighted_text,
    reply_draft = reply and reply:getInputText() or self.reply_draft,
    reply_cursor = reply and reply._input_widget.charpos or self.reply_cursor,
    reply_open = reply ~= nil,
    reply_keyboard = keyboard_visible,
    reply_overlay = overlay,
    reopen_owned_window = ActionMenu.captureReopen(self._actions_menu),
    request_failure = failure,
    include_reply_nearby = self.include_reply_nearby,
    _display_override = self._display_override,
    session_web_search_override = self.session_web_search_override,
    selection_data = self.selection_data,  -- Preserve for "Save to Note" feature
    -- Plugin/UI references for text selection dictionary lookup
    _plugin = self._plugin,
    _ui = self._ui,
    -- Callbacks (will be re-bound by recreate function)
    onAskQuestion = self.onAskQuestion,
    save_callback = self.save_callback,
    export_callback = self.export_callback,
    tag_callback = self.tag_callback,
    pin_callback = self.pin_callback,
    star_callback = self.star_callback,
    get_pin_state = self.get_pin_state,
    get_star_state = self.get_star_state,
    close_callback = self.close_callback,
    settings_callback = self.settings_callback,
    update_debug_callback = self.update_debug_callback,
  }
end

function ChatGPTViewer:restoreReply(state)
  self._restore_reply_keyboard = state.reply_keyboard
  self:askAnotherQuestion()
  if state.reply_overlay and self._reply_dialog then
    state.reply_overlay._assistant_reopen(self._reply_dialog)
  end
end

-- Restore scroll position after recreation
function ChatGPTViewer:restoreScrollPosition(scroll_ratio, refresh_mode)
  if self.scroll_text_w and scroll_ratio and scroll_ratio > 0 then
    -- The ratio identifies the middle of the visible content in both modes.
    self.scroll_text_w:scrollToRatio(scroll_ratio, false, refresh_mode)
  end
end

-- Helper to get display name for text alignment
local function getAlignmentDisplayName(align)
  if align == "justify" then return _("Justified")
  elseif align == "right" then return _("Right (RTL)")
  else return _("Left")
  end
end

-- Show viewer settings dialog (font size, text alignment)
function ChatGPTViewer:showViewerSettings(anchor, parent)
  local trigger = anchor or self._titlebar.left_button.dimen
  local actions = {
    {
      text = _("Font Size") .. ": " .. self.markdown_font_size,
      id = "font_size",
      callback = function()
        self:showFontSizeSpinner()
      end,
    },
    {
      text = _("Alignment") .. ": " .. getAlignmentDisplayName(self.text_align),
      id = "alignment",
      keeps_menu_open = true,
      callback = function(_, menu)
        local next_alignment = { left = "justify", justify = "right", right = "left" }
        local alignment = next_alignment[self.text_align or "justify"] or "justify"
        self.text_align = alignment
        if self.configuration and self.configuration.features then
          self.configuration.features.text_align = alignment
        end
        if self.settings_callback then
          self.settings_callback("features.text_align", alignment)
        end
        self:refreshMarkdownDisplay()
        UIManager:show(Notification:new{
          text = T(_("Alignment: %1"), getAlignmentDisplayName(alignment)),
          timeout = 2,
        })
        local button = menu:getButtonById("alignment")
        button:setText(_("Alignment") .. ": " .. getAlignmentDisplayName(alignment), button.width)
        UIManager:setDirty(menu, "ui", button.dimen)
      end,
    },
    {
      text = _("Reset to Defaults"),
      callback = function()
        self:resetViewerSettings()
      end,
    },
    {
      text = _("Show Reasoning"),
      enabled_func = function()
        return self:hasReasoningContent()
      end,
      callback = function()
        self:showReasoningViewer()
      end,
    },
    {
      text = self.show_debug_in_chat and _("Hide Debug") or _("Show Debug"),
      callback = function()
        self:toggleDebugMode()
      end,
    },
  }
  if self.translate_view then
    local language = self:getTranslationLanguageAction()
    local translation_actions = language and { language } or {}
    if self.original_highlighted_text and self.original_highlighted_text ~= "" then
      translation_actions[#translation_actions + 1] = {
        text = self.translate_hide_quote and _("Show Original") or _("Hide Original"),
        id = "toggle_quote",
        callback = function() self:toggleTranslateQuoteVisibility() end,
      }
    end
    translation_actions[#translation_actions + 1] = {
      text = self.render_markdown and _("View as plain text") or _("View formatted"),
      id = "toggle_markdown",
      callback = function() self:toggleMarkdown() end,
    }
    translation_actions[#translation_actions + 1] = {
      text = _("Open in Chat"),
      id = "expand_view",
      callback = function() self:expandToFullView() end,
    }
    local viewer_settings = actions
    translation_actions[#translation_actions + 1] = {
      text = _("More settings…"),
      id = "more_settings",
      opens_submenu = true,
      callback = function(anchor, menu)
        self:showAdaptiveSubmenu(anchor, _("View settings"), viewer_settings, menu)
      end,
    }
    actions = translation_actions
  end
  if self._show_sent_book_text and not Device:isTouchDevice() and not self._language_control then
    table.insert(actions, 1, self:getSentBookTextAction())
  end
  local title = _("View settings")
  if parent then
    self:showAdaptiveSubmenu(trigger, title, actions, parent)
    return
  end
  local max_width = math.min(self.frame.dimen.w - 2 * Size.margin.default, Screen:scaleBySize(440))
  local rows, width = ActionGrid.layout(actions, max_width)
  self:showActionsMenu(trigger, rows, width, title, not anchor, nil, nil, not anchor and self._titlebar)
end

-- Show font size spinner
function ChatGPTViewer:showFontSizeSpinner(draft)
  local spin_widget = SpinWidget:new{
    title_text = _("Font Size"),
    value = self.markdown_font_size,
    value_min = 12,
    value_max = 32,
    value_step = 1,
    default_value = 20,
    ok_text = _("Set"),
    callback = function(spin)
      self.markdown_font_size = spin.value

      -- Save to configuration and persist
      if self.configuration.features then
        self.configuration.features.markdown_font_size = spin.value
      end
      if self.settings_callback then
        self.settings_callback("features.markdown_font_size", spin.value)
      end

      -- Refresh display
      self:refreshMarkdownDisplay()

      UIManager:show(Notification:new{
        text = T(_("Font size set to %1"), spin.value),
        timeout = 2,
      })
    end,
  }
  if draft and draft ~= self.markdown_font_size then spin_widget:update(draft) end
  spin_widget._assistant_reopen = function(owner)
    owner:showFontSizeSpinner(spin_widget.value_widget:getValue())
  end
  self:showOwnedMenu(spin_widget)
end

-- Reset viewer settings to defaults
function ChatGPTViewer:resetViewerSettings()
  self.markdown_font_size = 20
  self.text_align = "justify"

  -- Save to configuration and persist
  if self.configuration.features then
    self.configuration.features.markdown_font_size = 20
    self.configuration.features.text_align = "justify"
  end
  if self.settings_callback then
    self.settings_callback("features.markdown_font_size", 20)
    self.settings_callback("features.text_align", "justify")
  end

  -- Refresh display
  self:refreshMarkdownDisplay()

  UIManager:show(Notification:new{
    text = _("Settings reset to defaults"),
    timeout = 2,
  })
end

-- Refresh the markdown display after settings change
function ChatGPTViewer:refreshMarkdownDisplay()
  if not self.render_markdown then
    return
  end

  -- Re-convert markdown with new settings and update display
  -- 1. Auto-linkify plain URLs, 2. Escape non-link brackets, 3. Convert tables
  local html_body, err = renderMarkdown(self.text)
  if err then
    logger.warn("ChatGPTViewer: could not generate HTML", err)
    html_body = "<pre>" .. util.htmlEscape(self.text or "Missing text.") .. "</pre>"
  end
  -- For dictionary popup with RTL language, use "starts with RTL" detection
  local dict_lang = self.configuration and self.configuration.features
      and self.configuration.features.dictionary_language
  local bidi_opts = { use_starts_with_rtl = (self.compact_view or self.dictionary_view) and Languages.isRTL(dict_lang) }
  html_body = addHtmlBidiAttributes(html_body, bidi_opts)

  -- Calculate current height
  local textw_height = self.textw:getSize().h

  -- Create new scroll widget with updated settings
  self.scroll_text_w = ScrollHtmlWidget:new {
    html_body = html_body,
    css = getViewerCSS(self.text_align),
    default_font_size = Screen:scaleBySize(self.markdown_font_size),
    width = self.width - 2 * self.text_padding - 2 * self.text_margin,
    height = textw_height - 2 * self.text_padding - 2 * self.text_margin,
    dialog = self,
    highlight_text_selection = true,
    html_link_tapped_callback = handleLinkTap,
  }

  -- Update the frame container
  self.textw:clear()
  self.textw[1] = self.scroll_text_w

  -- Refresh display
  UIManager:setDirty(self, function()
    return "ui", self.frame.dimen
  end)
end

return ChatGPTViewer
