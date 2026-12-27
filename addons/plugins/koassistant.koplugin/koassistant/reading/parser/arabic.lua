local Arabic = {}

-- Arabic diacritics normalization constants (built once)
-- All use string.char() for Lua 5.1 compatibility (no \xNN escapes)
local ARABIC_QUICK_CHECK_D8 = string.char(0xD8)
local ARABIC_QUICK_CHECK_D9 = string.char(0xD9)
local ARABIC_QUICK_CHECK_DB = string.char(0xDB)
-- Tashkeel: U+064B-U+065F (fathah, dammah, kasrah, shadda, sukun, etc.)
local TASHKEEL_PAT = string.char(0xD9) .. "[" .. string.char(0x8B) .. "-" .. string.char(0x9F) .. "]"
-- Quranic annotation signs: U+0610-U+061A
local SIGN_PAT = string.char(0xD8) .. "[" .. string.char(0x90) .. "-" .. string.char(0x9A) .. "]"
-- Quranic marks: U+06D6-U+06DC
local QURAN_MARK_PAT1 = string.char(0xDB) .. "[" .. string.char(0x96) .. "-" .. string.char(0x9C) .. "]"
-- Extended Quranic marks: U+06DE-U+06ED (includes U+06E1 small sukun)
local QURAN_MARK_PAT2 = string.char(0xDB) .. "[" .. string.char(0x9E) .. "-" .. string.char(0xAD) .. "]"
-- Individual characters to strip/replace
local SUPERSCRIPT_ALEF = string.char(0xD9, 0xB0)  -- U+0670 (dagger alef → regular alef)
local TATWEEL          = string.char(0xD9, 0x80)   -- U+0640
local WORD_JOINER      = string.char(0xE2, 0x81, 0xA0) -- U+2060
-- Alef normalization: variants → regular alef (U+0627)
local ALEF             = string.char(0xD8, 0xA7)   -- U+0627 regular alef
local ALEF_WASLA       = string.char(0xD9, 0xB1)   -- U+0671
local ALEF_MADDA       = string.char(0xD8, 0xA2)   -- U+0622
local ALEF_HAMZA_ABOVE = string.char(0xD8, 0xA3)   -- U+0623
local ALEF_HAMZA_BELOW = string.char(0xD8, 0xA5)   -- U+0625
-- Tanwin fathah + alef: accusative ending ًا — strip before tashkeel removal
local TANWIN_FATHAH_ALEF = string.char(0xD9, 0x8B, 0xD8, 0xA7) -- U+064B + U+0627

--- Normalize Arabic text for fuzzy matching.
--- Strips diacritical marks (tashkeel), Quranic annotation marks,
--- and normalizes alef variants to regular alef.
--- No-op on non-Arabic text (fast byte check).
--- @param str string Input string (typically already lowered)
--- @return string Normalized string
function Arabic.normalizeArabic(str)
    if not str or str == "" then return str end
    -- Quick check: skip if no Arabic-range leading bytes present
    if not str:find(ARABIC_QUICK_CHECK_D8, 1, true)
        and not str:find(ARABIC_QUICK_CHECK_D9, 1, true)
        and not str:find(ARABIC_QUICK_CHECK_DB, 1, true) then
        return str
    end
    -- Strip tanwin fathah + alef (accusative ending ًا) before tashkeel removal,
    -- so "نَارًا" normalizes to "نار" not "نارا"
    str = str:gsub(TANWIN_FATHAH_ALEF, "")
    -- Strip combining marks
    str = str:gsub(TASHKEEL_PAT, "")
    str = str:gsub(SIGN_PAT, "")
    str = str:gsub(QURAN_MARK_PAT1, "")
    str = str:gsub(QURAN_MARK_PAT2, "")
    str = str:gsub(SUPERSCRIPT_ALEF, ALEF)
    str = str:gsub(TATWEEL, "")
    str = str:gsub(WORD_JOINER, "")
    -- Normalize alef variants to regular alef
    str = str:gsub(ALEF_WASLA, ALEF)
    str = str:gsub(ALEF_MADDA, ALEF)
    str = str:gsub(ALEF_HAMZA_ABOVE, ALEF)
    str = str:gsub(ALEF_HAMZA_BELOW, ALEF)
    return str
end

--- Check whether a string contains Arabic script characters.
--- @param str string
--- @return boolean
function Arabic.containsArabic(str)
    if not str then return false end
    -- Arabic block leading bytes: 0xD8 covers U+0600-U+063F, 0xD9 covers U+0640-U+067F
    return str:find(ARABIC_QUICK_CHECK_D8, 1, true) ~= nil
        or str:find(ARABIC_QUICK_CHECK_D9, 1, true) ~= nil
end

-- SRELL optional combining marks class: tashkeel + superscript alef +
-- Quranic signs + Quranic marks + tatweel + ZWJ/ZWNJ + word joiner
local SRELL_OPT_MARKS = "[\\u064B-\\u065F\\u0670\\u0610-\\u061A\\u06D6-\\u06ED\\u0640\\u200C-\\u200D\\u2060]*"
-- Alef variants: match any alef form in the document
local SRELL_ALEF_CLASS = "[\\u0627\\u0671\\u0622\\u0623\\u0625]"
-- Arabic definite article ال (UTF-8)
local AL_PREFIX = string.char(0xD8, 0xA7, 0xD9, 0x84)
local AL_PREFIX_LEN = #AL_PREFIX

--- Convert a normalized Arabic string to a SRELL regex with optional combining marks.
--- @param normalized string Already-normalized Arabic text
--- @return string regex SRELL regex pattern
local function arabicToRegex(normalized)
    local parts = {}
    local i = 1
    local len = #normalized

    while i <= len do
        local b = normalized:byte(i)
        if b < 128 then
            if b == 0x20 then
                parts[#parts + 1] = "\\s+"
            else
                local ch = normalized:sub(i, i)
                if ch:match("[%.%+%*%?%[%]%^%$%(%)%{%}%|\\]") then
                    parts[#parts + 1] = "\\" .. ch
                else
                    parts[#parts + 1] = ch
                end
            end
            i = i + 1
        elseif b >= 0xC0 and b < 0xE0 then
            local b2 = normalized:byte(i + 1)
            if not b2 then break end
            local cp = (b - 0xC0) * 64 + (b2 - 0x80)
            if cp >= 0x0600 and cp <= 0x06FF then
                if cp == 0x0627 then
                    -- Alef: optional group — dagger alef (U+0670) in Quranic text
                    -- is consumed by preceding OPT_MARKS, so the full alef letter
                    -- may be absent. Making it optional lets "الغاشية" match "ٱلۡغَٰشِيَةِ".
                    parts[#parts + 1] = "(?:" .. SRELL_ALEF_CLASS .. SRELL_OPT_MARKS .. ")?"
                else
                    parts[#parts + 1] = string.format("\\u%04X", cp) .. SRELL_OPT_MARKS
                end
            else
                parts[#parts + 1] = string.format("\\u%04X", cp)
            end
            i = i + 2
        elseif b >= 0xE0 and b < 0xF0 then
            local b2, b3 = normalized:byte(i + 1), normalized:byte(i + 2)
            if not b2 or not b3 then break end
            local cp = (b - 0xE0) * 4096 + (b2 - 0x80) * 64 + (b3 - 0x80)
            parts[#parts + 1] = string.format("\\u%04X", cp)
            i = i + 3
        elseif b >= 0xF0 then
            i = i + 4
        else
            i = i + 1
        end
    end

    return table.concat(parts)
end

--- Strip Arabic definite article ال from the beginning and after spaces.
--- @param normalized string Already-normalized Arabic text
--- @return string stripped Text with ال removed, or original if no ال found
local function stripArabicArticle(normalized)
    local stripped = normalized
    if stripped:sub(1, AL_PREFIX_LEN) == AL_PREFIX then
        stripped = stripped:sub(AL_PREFIX_LEN + 1)
    end
    stripped = stripped:gsub(" " .. AL_PREFIX, " ")
    return stripped
end

--- Build a diacritics-tolerant regex for searching Arabic text.
--- Converts an Arabic search term into a SRELL-compatible regex where each
--- Arabic letter is followed by an optional combining marks class, so that
--- "الفلق" matches "ٱلْفَلَقِ" in diacritized text.
--- Also includes an ال-stripped alternative so "النادي" matches "نَادِيَهُۥ".
--- Returns nil for non-Arabic terms (caller should use plain search).
--- @param term string The search term
--- @return string|nil regex SRELL regex pattern, or nil if not Arabic
function Arabic.buildArabicSearchRegex(term)
    if not term or term == "" then return nil end
    if not Arabic.containsArabic(term) then return nil end

    local normalized = Arabic.normalizeArabic(term:lower())
    local regex = arabicToRegex(normalized)

    -- Also match without ال (definite article) on each word
    local stripped = stripArabicArticle(normalized)
    if stripped ~= normalized and #stripped > 4 then
        regex = regex .. "|" .. arabicToRegex(stripped)
    end

    return regex
end

Arabic.stripArticle = stripArabicArticle

return Arabic
