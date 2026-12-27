local _ = require("koassistant_gettext")

return function(ActionCache, store, CACHE_VERSION)
    local Entries = {}

    --- Get cached entry for an action
    --- @param document_path string The document file path
    --- @param action_id string The action ID (e.g., "xray", "recap")
    --- @return table|nil entry The cached entry, or nil if not found
    function Entries.get(document_path, action_id, cache)
        cache = cache or store.load(document_path)
        local entry = cache[action_id]
        if entry and entry.version == CACHE_VERSION then
            return entry
        end
        -- Ignore entries with old version
        return nil
    end

    function Entries.describeBookSource(entry)
        if entry.sent_book_sources then
            return #entry.sent_book_sources > 0 and _("Book text sent") or _("No book text sent")
        end
        if entry.used_book_text == true then return _("Based on extracted document text") end
        return _("Source unavailable")
    end

    --- Save an entry to cache
    --- @param document_path string The document file path
    --- @param action_id string The action ID (e.g., "xray", "recap")
    --- @param result string The AI response text
    --- @param progress_decimal number Progress as decimal (0.0-1.0)
    --- @param metadata table Optional metadata: { model = "model-name", used_annotations = true/false, used_book_text = true/false, previous_progress_decimal = number }
    --- @return boolean success Whether save succeeded
    function Entries.set(document_path, action_id, result, progress_decimal, metadata)
        if not document_path or not action_id or not result then
            return false
        end

        local cache = store.load(document_path)
        cache[action_id] = {
            progress_decimal = progress_decimal or 0,
            timestamp = os.time(),
            model = metadata and metadata.model or "",
            result = result,
            version = CACHE_VERSION,
            -- Track permission state when cache was built
            used_annotations = metadata and metadata.used_annotations,
            used_book_text = metadata and metadata.used_book_text,
            -- Track incremental update origin
            previous_progress_decimal = metadata and metadata.previous_progress_decimal,
            -- Track hidden flow state when cache was built (nil = no hidden flows)
            flow_visible_pages = metadata and metadata.flow_visible_pages,
            -- Raw page number for extraction math (flow-aware progress can't be used for page calculations)
            progress_page = metadata and metadata.progress_page,
            -- Full-document X-Ray (entire document, not spoiler-free)
            full_document = metadata and metadata.full_document,
            -- Track reasoning and web search usage
            used_reasoning = metadata and metadata.used_reasoning,
            web_search_used = metadata and metadata.web_search_used,
            -- Track source mode at generation time (for source indication in viewers)
            source_mode = metadata and metadata.source_mode,
            -- The bounded preview records what was sent with the latest request.
            sent_book_sources = metadata and metadata.sent_book_sources,
            -- Track unavailable data at generation time (pre-formatted string for artifact viewer)
            unavailable_data_text = metadata and metadata.unavailable_data_text,
            -- Section X-Ray scope metadata
            scope_label = metadata and metadata.scope_label,
            scope_start_page = metadata and metadata.scope_start_page,
            scope_end_page = metadata and metadata.scope_end_page,
            scope_start_xpointer = metadata and metadata.scope_start_xpointer,
            scope_end_xpointer = metadata and metadata.scope_end_xpointer,
            scope_page_summary = metadata and metadata.scope_page_summary,
        }

        return store.save(document_path, cache)
    end

    --- Clear cached entry for an action
    --- @param document_path string The document file path
    --- @param action_id string The action ID to clear
    --- @return boolean success Whether clear succeeded
    function Entries.clear(document_path, action_id)
        local cache = store.load(document_path)
        if cache[action_id] then
            cache[action_id] = nil
            return store.save(document_path, cache)
        end
        return true -- Nothing to clear
    end

    --- Check if cache exists for an action
    --- @param document_path string The document file path
    --- @param action_id string The action ID to check
    --- @return boolean exists Whether a cache entry exists
    function Entries.exists(document_path, action_id)
        return ActionCache.get(document_path, action_id) ~= nil
    end

    -- The artifact viewer exposes the document-level cache, but some actions
    -- also save an action-specific copy and Wiki can derive entries from X-Ray.
    local related_action_keys = {
        [ActionCache.XRAY_CACHE_KEY] = "xray",
        [ActionCache.ANALYZE_CACHE_KEY] = "analyze_full_document",
        [ActionCache.SUMMARY_CACHE_KEY] = "summarize_full_document",
    }

    function Entries.clearArtifact(document_path, key)
        local related_key = related_action_keys[key]
        if not related_key then return ActionCache.clear(document_path, key) end
        local cache = store.load(document_path)
        cache[key] = nil
        cache[related_key] = nil
        if key == ActionCache.XRAY_CACHE_KEY then
            local prefix = ActionCache.WIKI_PREFIX
            for cache_key in pairs(cache) do
                if type(cache_key) == "string" and cache_key:sub(1, #prefix) == prefix then
                    cache[cache_key] = nil
                end
            end
        end
        return store.save(document_path, cache)
    end

    return Entries
end
