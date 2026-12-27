local Catalog = {}

local function fileEntry(id, domain)
    local display_suffix = domain.source == "builtin" and "" or " (file)"
    return {
        id = id,
        name = domain.name,
        context = domain.context,
        source = domain.source,
        display_name = domain.name .. display_suffix,
        external = domain.source ~= "builtin",
        metadata = domain.metadata,  -- Tokens, Notes from file comments
    }
end

local function customEntry(domain)
    return {
        id = domain.id,
        name = domain.name or domain.id,
        context = domain.context,
        source = "ui",
        display_name = (domain.name or domain.id) .. " (custom)",
    }
end

-- A custom entry takes precedence in the list. Direct lookup checks files first.
function Catalog.collect(file_domains, custom_domains)
    local all_domains = {}
    for id, domain in pairs(file_domains) do
        all_domains[id] = fileEntry(id, domain)
    end
    -- Add UI-created domains
    if custom_domains and type(custom_domains) == "table" then
        for _, domain in ipairs(custom_domains) do
            if domain.id and domain.context then
                all_domains[domain.id] = customEntry(domain)
            end
        end
    end

    return all_domains
end

function Catalog.sorted(all)
    local sorted = {}

    for _, domain in pairs(all) do
        table.insert(sorted, domain)
    end

    table.sort(sorted, function(a, b)
        -- Built-ins first, then folders, then UI
        local order = { builtin = 1, folder = 2, ui = 3 }
        if order[a.source] ~= order[b.source] then
            return order[a.source] < order[b.source]
        end
        return (a.display_name or a.name) < (b.display_name or b.name)
    end)

    return sorted
end

function Catalog.find(id, file_domains, custom_domains)
    if file_domains[id] then
        return fileEntry(id, file_domains[id])
    end

    -- Check UI-created domains
    if custom_domains and type(custom_domains) == "table" then
        for _, domain in ipairs(custom_domains) do
            if domain.id == id then
                return customEntry(domain)
            end
        end
    end

    return nil
end

return Catalog
