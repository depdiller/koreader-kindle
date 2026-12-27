local Sources = {}
local SOURCE_PREVIEW_BYTES = 16 * 1024

function Sources.ranges(content, sources)
    -- Store ranges into the sent message so saved chats keep provenance
    -- without storing a second copy of excerpts or full documents.
    local ranges = {}
    for _, source in ipairs(sources or {}) do
        local first, last = content:find(source.text, 1, true)
        if first then
            ranges[#ranges + 1] = { kind = source.kind, first = first, last = last }
        end
    end
    return #ranges > 0 and ranges or nil
end

local function isSourceRange(message, range)
    local first, last = range.first, range.last
    return type(range.kind) == "string" and type(message.content) == "string"
        and type(first) == "number" and type(last) == "number"
        and first >= 1 and last >= first and last <= #message.content
end

local function visit(messages, user, accept)
    for _, message in ipairs(messages) do
        if message.role == user and message.book_sources then
            for _, range in ipairs(message.book_sources) do
                if isSourceRange(message, range) then accept(message.content, range) end
            end
        end
    end
end

function Sources.kinds(messages, user)
    local kinds = {}
    visit(messages, user, function(_, range) kinds[range.kind] = true end)
    return kinds
end

function Sources.preview(messages, user)
    local sources, seen = {}, {}
    visit(messages, user, function(content, range)
        local last = math.min(range.last, range.first + SOURCE_PREVIEW_BYTES - 1)
        if last < range.last then
            -- Leave a complete UTF-8 character at the end of the preview.
            while content:byte(last + 1) >= 128 and content:byte(last + 1) < 192 do
                last = last - 1
            end
        end
        local value = content:sub(range.first, last)
        local truncated = last < range.last
        local key = range.kind .. (truncated and "1" or "0") .. value
        if not seen[key] then
            seen[key] = true
            sources[#sources + 1] = { kind = range.kind, text = value, truncated = truncated or nil }
        end
    end)
    return sources
end

return Sources
