--[[--
Displays some text in a scrollable view.

@usage
    local chatgptviewer = ChatGPTViewer:new{
        title = _("I can scroll!"),
        text = _("I'll need to be longer than this example to scroll."),
    }
    UIManager:show(chatgptviewer)
]]
-- Keep KOReader dependency initialization in its original order across the UI adapters.
local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
require("ui/widget/button")
local ButtonDialog = require("ui/widget/buttondialog")
require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
require("ui/widget/checkbutton")
local Device = require("device")
local logger = require("logger")
local Geom = require("ui/geometry")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local GestureRange = require("ui/gesturerange")
require("ui/widget/horizontalgroup")
require("ui/widget/horizontalspan")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local MovableContainer = require("ui/widget/container/movablecontainer")
local Notification = require("ui/widget/notification")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local ScrollHtmlWidget = require("ui/widget/scrollhtmlwidget")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
require("ui/widget/textwidget")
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
require("ui/widget/spinwidget")
local UIConstants = require("koassistant_ui.constants")
local ActionGrid = require("koassistant_ui.action_grid")
local ActionMenu = require("koassistant_ui.action_menu")
require("koassistant_ui.request_scroll")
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

require("koassistant_ui.viewer_menu")(ChatGPTViewer)
require("koassistant_ui.viewer_vocabulary")(ChatGPTViewer, getLatestResponse)
require("koassistant_ui.viewer_translation")(ChatGPTViewer, showContentPicker)
require("koassistant_ui.viewer_language")(ChatGPTViewer)

local Request = require("koassistant_request")
ChatGPTViewer.nearbyDefaultKey = Request.nearbyDefaultKey
ChatGPTViewer.setRequestNearby = Request.setRequestNearby

function ChatGPTViewer.hasNearbyText(selection, nearby)
  return Request.hasNearbyText(selection, nearby, util.trim)
end

function ChatGPTViewer:rerunAction(action, update_features)
  local config = self.configuration
  local request, selected = Request.rerun(config, action)
  if update_features then update_features(request.features) end
  require("koassistant_dialogs").executeDirectAction(config._rerun_ui, selected,
    self.original_highlighted_text, request, config._rerun_plugin, self)
end

function ChatGPTViewer:isExplainResult()
  local action = self.configuration._rerun_action
  return action and action.id == "explain" and self.title ~= _("Chat")
end

local function markPassage(selection)
  local quote = package.loaded.kindle_quote_style
  return quote and quote.mark(selection) or "【" .. selection .. "】"
end

local Header = require("koassistant_ui.viewer_header")
local Toolbar = require("koassistant_ui.viewer_toolbar")
local Passage = require("koassistant_ui.passage_preview")

local Commands = require("koassistant_ui.viewer_commands")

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
  local source = self._language_control and debug.getinfo(1, "S").source:sub(2) or ""
  local titlebar = Header(self, reading_result, selection, source:match("^(.*[/])") or "")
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
  local navigation = Commands.chat(self, chat_toolbar, chat_actions, selection, explain)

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

  local more = Commands.dictionary(self, chat_toolbar, dictionary_actions, dictionary_buttons, definition_result)
  Toolbar(self, chat_toolbar, dictionary_buttons, simple_view_buttons, more, navigation, explain)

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
  textw_height = Passage(self, body, textw_height, explain, features, markPassage)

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

ChatGPTViewer.closeComposerOverlay = require("koassistant_ui.composer_overlay").close
local clearTextHighlight = require("koassistant_ui.request_view").clearHighlight
require("koassistant_ui.request_options")(ChatGPTViewer, markPassage, addHtmlBidiAttributes)
require("koassistant_ui.reading_actions")(ChatGPTViewer)
require("koassistant_ui.request_failure")(ChatGPTViewer, showChoiceDialog)
require("koassistant_ui.reply_composer").install(ChatGPTViewer)

function ChatGPTViewer:_cancelPendingScroll()
  if self._pending_scroll then
    UIManager:unschedule(self._pending_scroll)
    self._pending_scroll = nil
  end
end

-- A queued task may have already been taken off the scheduler by the time
-- the viewer is closed, rebuilt or given a newer answer.
function ChatGPTViewer:_scheduleScroll(to_question)
  self:_cancelPendingScroll()
  local widget = self.scroll_text_w
  if not widget then return end
  local function scroll()
    if self._pending_scroll ~= scroll then return end
    self._pending_scroll = nil
    if widget ~= self.scroll_text_w or not UIManager:isWidgetShown(self) then return end
    if to_question then
      local ratio = self:calculateLastQuestionRatio()
      if widget.scrollToRatio then
        widget:scrollToRatio(ratio)
      elseif widget.scrollToBottom and ratio >= 0.9 then
        widget:scrollToBottom()
      end
    elseif self.render_markdown then
      widget:scrollToRatio(1)
    elseif widget.scrollToBottom then
      widget:scrollToBottom()
    end
  end
  self._pending_scroll = scroll
  UIManager:scheduleIn(0.1, scroll)
end

function ChatGPTViewer:onCloseWidget()
  self:_cancelPendingScroll()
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

  if self.scroll_to_last_question or self.scroll_to_bottom then
    self:_scheduleScroll(self.scroll_to_last_question)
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
  self:_cancelPendingScroll()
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
  end

  if scroll_to_bottom then self:_scheduleScroll(false) end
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

require("koassistant_ui.viewer_settings")(ChatGPTViewer)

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
