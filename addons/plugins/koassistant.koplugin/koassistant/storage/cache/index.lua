return function(ActionCache, settings, ARTIFACT_KEYS, CACHE_VERSION)
    --- Update the artifact index in g_reader_settings after any cache mutation.
    --- Scans the in-memory cache table for known artifact keys and updates the index entry.
    --- @param document_path string The document file path
    --- @param cache table|nil The current cache table (nil = removed)
    return function(document_path, cache)
        if not document_path
            or document_path == "__GENERAL_CHATS__"
            or document_path == "__MULTI_BOOK_CHATS__" then
            return
        end

        local index = settings():readSetting("koassistant_artifact_index", {})

        if not cache then
            -- Cache file deleted
            if index[document_path] then
                index[document_path] = nil
                settings():saveSetting("koassistant_artifact_index", index)
                settings():flush()
            end
            return
        end

        -- Count valid artifact entries and find most recent timestamp
        local count = 0
        local latest = 0
        for _idx, key in ipairs(ARTIFACT_KEYS) do
            local entry = cache[key]
            if entry and type(entry) == "table" and entry.version == CACHE_VERSION and entry.result then
                count = count + 1
                if (entry.timestamp or 0) > latest then
                    latest = entry.timestamp or 0
                end
            end
        end
        -- Also count section X-Ray and wiki entries (prefix scan)
        local section_prefix = ActionCache.SECTION_XRAY_PREFIX
        local section_prefix_len = #section_prefix
        local wiki_prefix = ActionCache.WIKI_PREFIX
        local wiki_prefix_len = #wiki_prefix
        for key, entry in pairs(cache) do
            if type(key) == "string" and type(entry) == "table"
               and entry.version == CACHE_VERSION and entry.result then
                if key:sub(1, section_prefix_len) == section_prefix
                   or key:sub(1, wiki_prefix_len) == wiki_prefix then
                    count = count + 1
                    if (entry.timestamp or 0) > latest then
                        latest = entry.timestamp or 0
                    end
                end
            end
        end

        local changed = false
        if count > 0 then
            local prev = index[document_path]
            if not prev or prev.count ~= count or prev.modified ~= latest then
                index[document_path] = { modified = latest, count = count }
                changed = true
            end
        elseif index[document_path] then
            index[document_path] = nil
            changed = true
        end

        if changed then
            settings():saveSetting("koassistant_artifact_index", index)
            settings():flush()
        end
    end
end
