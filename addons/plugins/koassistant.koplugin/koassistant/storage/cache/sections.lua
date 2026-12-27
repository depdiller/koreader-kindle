return function(ActionCache, store, CACHE_VERSION)
    local Sections = {}

    --- Get all sections for a given prefix, sorted by start page.
    --- @param document_path string The document file path
    --- @param prefix string The section prefix (e.g., ActionCache.SECTION_XRAY_PREFIX)
    --- @return table Array of { key, label, data } sorted by scope_start_page
    function Sections.getSections(document_path, prefix, cache)
        if not document_path or not prefix then return {} end
        cache = cache or store.load(document_path)
        local sections = {}
        local prefix_len = #prefix
        for key, entry in pairs(cache) do
            if type(key) == "string" and key:sub(1, prefix_len) == prefix
               and type(entry) == "table" and entry.version == CACHE_VERSION and entry.result then
                table.insert(sections, {
                    key = key,
                    label = entry.scope_label or key:sub(prefix_len + 1),
                    data = entry,
                })
            end
        end
        table.sort(sections, function(a, b)
            return (a.data.scope_start_page or 0) < (b.data.scope_start_page or 0)
        end)
        return sections
    end

    --- Get count of sections for a given prefix (lightweight, no full data load).
    --- @param document_path string The document file path
    --- @param prefix string The section prefix
    --- @return number count
    function Sections.getSectionCount(document_path, prefix)
        if not document_path or not prefix then return 0 end
        local cache = store.load(document_path)
        local count = 0
        local prefix_len = #prefix
        for key, entry in pairs(cache) do
            if type(key) == "string" and key:sub(1, prefix_len) == prefix
               and type(entry) == "table" and entry.version == CACHE_VERSION and entry.result then
                count = count + 1
            end
        end
        return count
    end

    --- Clear all section entries for a given prefix.
    --- @param document_path string The document file path
    --- @param prefix string The section prefix
    --- @return boolean success
    function Sections.clearSections(document_path, prefix)
        if not prefix then return true end
        local cache = store.load(document_path)
        local found = false
        local prefix_len = #prefix
        for key, _v in pairs(cache) do
            if type(key) == "string" and key:sub(1, prefix_len) == prefix then
                cache[key] = nil
                found = true
            end
        end
        if found then
            return store.save(document_path, cache)
        end
        return true
    end

    --- Get the section prefix for an action, based on its cache key or action ID.
    --- @param action_id string The action ID or document cache type
    --- @return string|nil prefix The section prefix, or nil if action doesn't support sections
    function Sections.getSectionPrefix(action_id)
        -- Map document cache keys to their section type
        if action_id == "_xray_cache" or action_id == "xray" then return ActionCache.SECTION_PREFIXES.xray end
        if action_id == "_summary_cache" or action_id == "summarize_full_document" then return ActionCache.SECTION_PREFIXES.summary end
        if action_id == "_analyze_cache" or action_id == "analyze_full_document" then return ActionCache.SECTION_PREFIXES.analyze end
        return ActionCache.SECTION_PREFIXES[action_id]
    end

    -- Maps action IDs to SECTION_GROUP_NAMES keys (for actions whose ID differs from section type)
    local SECTION_TYPE_FOR_ACTION = {
        summarize_full_document = "summary",
        analyze_full_document = "analyze",
    }

    --- Get the section group display name for a section type or action ID.
    --- @param key string The section type key (e.g., "xray", "summary") or action ID (e.g., "summarize_full_document")
    --- @return string|nil display name, or nil if not found
    function Sections.getSectionGroupName(key)
        local section_type = SECTION_TYPE_FOR_ACTION[key] or key
        return ActionCache.SECTION_GROUP_NAMES[section_type]
    end

    -- Backward-compatible wrappers for X-Ray-specific callers

    --- Get all section X-Rays for a document, sorted by start page.
    --- @param document_path string The document file path
    --- @return table Array of { key, label, data } sorted by scope_start_page
    function Sections.getSectionXrays(document_path)
        return ActionCache.getSections(document_path, ActionCache.SECTION_XRAY_PREFIX)
    end

    --- Get count of section X-Rays for a document.
    --- @param document_path string The document file path
    --- @return number count
    function Sections.getSectionXrayCount(document_path)
        return ActionCache.getSectionCount(document_path, ActionCache.SECTION_XRAY_PREFIX)
    end

    --- Clear all section X-Ray entries for a document.
    --- @param document_path string The document file path
    --- @return boolean success
    function Sections.clearSectionXrays(document_path)
        return ActionCache.clearSections(document_path, ActionCache.SECTION_XRAY_PREFIX)
    end

    --- Check if any X-Ray exists for a document (main or section).
    --- Lightweight check for button visibility gating.
    --- @param document_path string The document file path
    --- @return boolean
    function Sections.hasAnyXray(document_path)
        if not document_path then return false end
        local cached = ActionCache.getXrayCache(document_path)
        if cached and cached.result then return true end
        return ActionCache.getSectionXrayCount(document_path) > 0
    end

    return Sections
end
