local Search = {}

function Search.hasGrounding(metadata)
    return metadata and ((metadata.webSearchQueries and #metadata.webSearchQueries > 0)
        or (metadata.groundingChunks and #metadata.groundingChunks > 0)
        or (metadata.groundingSupports and #metadata.groundingSupports > 0))
end

function Search.waitingForResults(candidate, parts)
    if not Search.hasGrounding(candidate.groundingMetadata) then return false end
    for _, part in ipairs(parts or {}) do
        if part.text and part.text ~= "" then return false end
    end
    return true
end

-- OpenAI and xAI signal search tools. OpenRouter sends an annotation.
function Search.isSearchDelta(delta)
    for _, tool in ipairs(delta.tool_calls or {}) do
        if tool.type == "web_search" or tool.type == "live_search" then return true end
        local fn = tool["function"]
        if fn and (fn.name == "web_search" or fn.name == "live_search") then return true end
    end
    for _, annotation in ipairs(delta.annotations or {}) do
        if annotation.type == "url_citation" then return true end
    end
    return false
end

return Search
