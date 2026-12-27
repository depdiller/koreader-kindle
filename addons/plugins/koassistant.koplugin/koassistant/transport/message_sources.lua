local replace_placeholder = require("koassistant.transport.placeholder")

-- Keep source text opaque until context and template expansion are finished.
return function()
    local sources, deferred = {}, {}

    local function recordSource(kind, value)
        if kind and value and value ~= "" then
            sources[#sources + 1] = { kind = kind, text = value }
        end
    end

    local function insertSource(text, placeholder, replacement, kind, value)
        if not value or value == "" or not text:find(placeholder, 1, true) then
            return replace_placeholder(text, placeholder, replacement)
        end
        recordSource(kind, value)
        deferred[#deferred + 1] = replacement
        -- Keep literal book text out of subsequent template substitutions.
        return replace_placeholder(text, placeholder, "\0koa-source:" .. #deferred .. "\0")
    end

    local function resolveSources(text)
        if #deferred == 0 then return text end
        return (text:gsub("%zkoa%-source:(%d+)%z", function(index)
            return deferred[tonumber(index)]
        end))
    end

    return {
        values = sources,
        record = recordSource,
        insert = insertSource,
        resolve = resolveSources,
    }
end
