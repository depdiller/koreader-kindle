return function(ActionCache, store, CACHE_VERSION)
    local Wiki = {}

    --- Clear all wiki entries for a document
    --- @param document_path string The document file path
    --- @return boolean success
    function Wiki.clearWikiEntries(document_path)
        local cache = store.load(document_path)
        local found = false
        local prefix_len = #ActionCache.WIKI_PREFIX
        for key, _v in pairs(cache) do
            if type(key) == "string" and key:sub(1, prefix_len) == ActionCache.WIKI_PREFIX then
                cache[key] = nil
                found = true
            end
        end
        if found then
            return store.save(document_path, cache)
        end
        return true
    end

    --- Get a wiki entry for a specific item
    --- @param document_path string The document file path
    --- @param category_key string The X-Ray category (e.g., "characters")
    --- @param item_name string The item name
    --- @return table|nil cached entry
    function Wiki.getWikiEntry(document_path, category_key, item_name)
        return ActionCache.get(document_path, ActionCache.WIKI_PREFIX .. category_key .. ":" .. item_name)
    end

    --- Save a wiki entry for a specific item
    --- @param document_path string The document file path
    --- @param category_key string The X-Ray category
    --- @param item_name string The item name
    --- @param result string The wiki text
    --- @param metadata table Optional: { model, used_reasoning, web_search_used }
    --- @return boolean success
    function Wiki.setWikiEntry(document_path, category_key, item_name, result, metadata)
        return ActionCache.set(document_path, ActionCache.WIKI_PREFIX .. category_key .. ":" .. item_name, result, nil, metadata)
    end

    --- Clear a single wiki entry
    --- @param document_path string The document file path
    --- @param category_key string The X-Ray category
    --- @param item_name string The item name
    --- @return boolean success
    function Wiki.clearWikiEntry(document_path, category_key, item_name)
        return ActionCache.clear(document_path, ActionCache.WIKI_PREFIX .. category_key .. ":" .. item_name)
    end

    --- Get all wiki entries for a document, sorted alphabetically by item name.
    --- @param document_path string The document file path
    --- @return table Array of { key, label, category_key, item_name, data }
    function Wiki.getWikiEntries(document_path, cache)
        if not document_path then return {} end
        cache = cache or store.load(document_path)
        local entries = {}
        local prefix = ActionCache.WIKI_PREFIX
        local prefix_len = #prefix
        for key, entry in pairs(cache) do
            if type(key) == "string" and key:sub(1, prefix_len) == prefix
               and type(entry) == "table" and entry.version == CACHE_VERSION and entry.result then
                -- Key format: _wiki:category_key:item_name
                local rest = key:sub(prefix_len + 1)
                local cat_key, item_name = rest:match("^([^:]+):(.+)$")
                table.insert(entries, {
                    key = key,
                    label = item_name or rest,
                    category_key = cat_key or "",
                    item_name = item_name or rest,
                    data = entry,
                })
            end
        end
        table.sort(entries, function(a, b)
            return (a.label or "") < (b.label or "")
        end)
        return entries
    end

    return Wiki
end
