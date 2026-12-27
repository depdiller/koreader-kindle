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

return protectMarkdownCode
