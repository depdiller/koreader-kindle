local Schema = require("koassistant.reading.parser.schema")

local Decode = {}

--- Detect whether a cache result string is JSON or legacy markdown
--- Checks for raw JSON, code-fenced JSON, and JSON preceded by text
--- @param result string The cached result text
--- @return boolean is_json True if result appears to be JSON
function Decode.isJSON(result)
    if type(result) ~= "string" then return false end
    -- Raw JSON starting with {
    if result:match("^%s*{") then return true end
    -- Code-fenced JSON (```json ... ``` or ``` { ... ```)
    if result:match("```json%s*{") or result:match("```%s*{") then return true end
    -- JSON embedded after some preamble text (look for { within first 200 chars)
    local first_brace = result:find("{")
    if first_brace and first_brace <= 200 then return true end
    return false
end

-- Build normalized key → canonical key map for fuzzy matching.
-- Normalizing = lowercase + strip separators (_, -, spaces).
-- Catches all variants: camelCase, PascalCase, kebab-case, concatenated, etc.
local CANONICAL_KEY_MAP = {}
local function normalizeKeyString(key)
    return key:lower():gsub("[_%- ]", "")
end
for _idx, key in ipairs(Schema.fiction) do
    CANONICAL_KEY_MAP[normalizeKeyString(key)] = key
end
for _idx, key in ipairs(Schema.nonfiction) do
    CANONICAL_KEY_MAP[normalizeKeyString(key)] = key
end
for _idx, key in ipairs(Schema.academic) do
    CANONICAL_KEY_MAP[normalizeKeyString(key)] = key
end

--- Normalize AI-hallucinated key variants to canonical names in-place.
--- Uses normalize-based matching: lowercase + strip separators → match canonical.
--- Unknown keys that don't match any canonical key are silently ignored.
--- @param data table Candidate parsed data
local function normalizeKeyAliases(data)
    if type(data) ~= "table" then return end
    local to_rename = {}
    for key, value in pairs(data) do
        if type(key) == "string" then
            local canonical = CANONICAL_KEY_MAP[normalizeKeyString(key)]
            if canonical and canonical ~= key and not data[canonical] then
                to_rename[key] = { canonical = canonical, value = value }
            end
        end
    end
    for old_key, info in pairs(to_rename) do
        data[info.canonical] = info.value
        data[old_key] = nil
    end
end

--- Check if a table looks like valid X-Ray data (has at least one recognized category key)
--- Also infers and sets the type field if missing.
--- @param data table Candidate parsed data
--- @return boolean valid True if data has recognized X-Ray structure
local function isValidXrayData(data)
    if type(data) ~= "table" then return false end
    -- Check for error response
    if data.error then return true end
    -- Normalize common key variants before checking
    normalizeKeyAliases(data)
    -- Check for fiction keys
    for _idx, key in ipairs(Schema.fiction) do
        if data[key] then
            if not data.type then data.type = "fiction" end
            return true
        end
    end
    -- Check for academic keys (before nonfiction: unique keys come first in array)
    for _idx, key in ipairs(Schema.academic) do
        if data[key] then
            if not data.type then data.type = "academic" end
            return true
        end
    end
    -- Check for non-fiction keys
    for _idx, key in ipairs(Schema.nonfiction) do
        if data[key] then
            if not data.type then data.type = "nonfiction" end
            return true
        end
    end
    return false
end

--- Attempt to extract valid JSON from a potentially wrapped response
--- Tries: raw decode, code fence stripping, first-brace-to-last-brace extraction
--- Accepts any table with recognized X-Ray category keys (type field inferred if missing).
--- @param text string The raw AI response
--- @return table|nil data Parsed Lua table, or nil on failure
--- @return string|nil err Error message if all attempts failed
function Decode.parse(text, decode)
    if type(text) ~= "string" or text == "" then
        return nil, "empty input"
    end

    -- Attempt 1: direct decode
    local ok, data = pcall(decode, text)
    if ok and isValidXrayData(data) then
        return data, nil
    end

    -- Attempt 2: strip markdown code fences (find-based to cross newlines)
    local fence_open = text:find("```json%s*\n") or text:find("```%s*\n")
    if fence_open then
        local content_start = text:find("\n", fence_open) + 1
        local fence_close = text:find("\n%s*```%s*$")
        local stripped = fence_close
            and text:sub(content_start, fence_close - 1)
            or text:sub(content_start)
        ok, data = pcall(decode, stripped)
        if ok and isValidXrayData(data) then
            return data, nil
        end
    end

    -- Attempt 3: extract from first { to last }
    local first_brace = text:find("{")
    -- Scan backwards (Lua's .* doesn't cross newlines)
    local last_brace
    for i = #text, 1, -1 do
        if text:byte(i) == 125 then -- }
            last_brace = i
            break
        end
    end
    if first_brace and last_brace and last_brace > first_brace then
        local extracted = text:sub(first_brace, last_brace)
        ok, data = pcall(decode, extracted)
        if ok and isValidXrayData(data) then
            return data, nil
        end
    end

    return nil, "failed to parse JSON from response"
end

return Decode
