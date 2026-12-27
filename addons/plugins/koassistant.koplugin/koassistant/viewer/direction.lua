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

local function markPassage(selection)
  local quote = package.loaded.kindle_quote_style
  return quote and quote.mark(selection) or "【" .. selection .. "】"
end

return { mark = markPassage, fixIPA = fixIPABidi, dominant = hasDominantRTL, latest = getLatestResponse }
