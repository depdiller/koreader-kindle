local Format = {}

-- Alternate translations and definitions differ only in the position of the list.
local function addEntries(details, entries, column)
    for _, entry in ipairs(entries) do
        if type(entry) == "table" and type(entry[column]) == "table" then
            if type(entry[1]) == "string" then details[#details + 1] = entry[1] end
            for _, item in ipairs(entry[column]) do
                if type(item) == "table" and type(item[1]) == "string" then
                    details[#details + 1] = "• " .. item[1]
                end
            end
        end
    end
end

function Format.plain(translation, details)
    return details == "" and translation or translation .. "\n\n" .. details
end

-- Keep markup out of clipboard text. Do not interpret literal markers from the provider.
local function display(translation, details, headings, plain_details, style)
    local plaintext = translation .. plain_details
    if plaintext:find(style.PTF_BOLD_START, 1, true) or plaintext:find(style.PTF_BOLD_END, 1, true) then
        return nil
    end
    local function bold(text)
        return style.PTF_BOLD_START .. text .. style.PTF_BOLD_END
    end
    local main = translation
    if #translation <= 96 and not translation:find("\n", 1, true) then main = bold(translation) end
    for _, index in ipairs(headings) do
        details[index] = bold(details[index])
    end
    local text = style.PTF_HEADER .. main
    if #details > 0 then text = text .. "\n\n" .. table.concat(details, "\n") end
    return text
end

function Format.parse(result, _, style)
    if type(result) ~= "table" or type(result[1]) ~= "table" then return end
    local translated, romanized, details, headings = {}, {}, {}, {}
    local function addHeading(label)
        if #details > 0 then details[#details + 1] = "" end
        details[#details + 1] = label
        headings[#headings + 1] = #details
    end
    for _, part in ipairs(result[1]) do
        if type(part) == "table" then
            if type(part[1]) == "string" then translated[#translated + 1] = part[1] end
            if type(part[4]) == "string" then romanized[#romanized + 1] = part[4] end
        end
    end
    if #translated == 0 then return end
    if #romanized > 0 then
        addHeading(_("Romanization"))
        details[#details + 1] = table.concat(romanized, " ")
    end
    if type(result[6]) == "table" and #result[6] > 0 then
        addHeading(_("Alternate translations:"))
        addEntries(details, result[6], 3)
    end
    if type(result[13]) == "table" and #result[13] > 0 then
        addHeading(_("Definition:"))
        addEntries(details, result[13], 2)
    end
    local translation = table.concat(translated, " ")
    if not translation:find("%S") then return end
    local plain_details = table.concat(details, "\n")
    return translation, plain_details, display(translation, details, headings, plain_details, style)
end

return Format
