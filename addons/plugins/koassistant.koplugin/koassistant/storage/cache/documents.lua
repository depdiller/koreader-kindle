return function(ActionCache)
    local Documents = {}

    --- Get cached X-Ray (partial document analysis to reading position)
    --- @param document_path string The document file path
    --- @return table|nil entry { result, progress_decimal, timestamp, model, used_annotations, used_book_text } or nil
    ---   used_annotations: Whether annotations were included when building this cache.
    ---   used_book_text: Whether book text extraction was used. false = AI training data only.
    ---   Use these to determine what permissions are required to read the cache.
    function Documents.getXrayCache(document_path)
        return ActionCache.get(document_path, ActionCache.XRAY_CACHE_KEY)
    end

    --- Save X-Ray to reusable cache
    --- @param document_path string The document file path
    --- @param result string The X-Ray text
    --- @param progress_decimal number Progress as decimal (0.0-1.0)
    --- @param metadata table Optional: { model = "model-name", used_annotations = true/false, used_book_text = true/false }
    ---   used_annotations: Track whether annotations were included when building this cache.
    ---   used_book_text: Track whether book text extraction was used. false = AI training data only.
    ---   When reading the cache, permissions are only required for data that was actually used.
    --- @return boolean success
    function Documents.setXrayCache(document_path, result, progress_decimal, metadata)
        return ActionCache.set(document_path, ActionCache.XRAY_CACHE_KEY, result, progress_decimal, metadata)
    end

    --- Get cached document analysis (full document deep analysis)
    --- @param document_path string The document file path
    --- @return table|nil entry { result, progress_decimal, timestamp, model, used_book_text } or nil
    ---   used_book_text: Whether book text extraction was used. false = AI training data only.
    function Documents.getAnalyzeCache(document_path)
        return ActionCache.get(document_path, ActionCache.ANALYZE_CACHE_KEY)
    end

    --- Save document analysis to reusable cache
    --- @param document_path string The document file path
    --- @param result string The analysis text
    --- @param progress_decimal number Progress (typically 1.0 for full document)
    --- @param metadata table Optional: { model = "model-name", used_book_text = true/false }
    --- @return boolean success
    function Documents.setAnalyzeCache(document_path, result, progress_decimal, metadata)
        return ActionCache.set(document_path, ActionCache.ANALYZE_CACHE_KEY, result, progress_decimal, metadata)
    end

    --- Get cached document summary (full document summary)
    --- @param document_path string The document file path
    --- @return table|nil entry { result, progress_decimal, timestamp, model, used_book_text } or nil
    ---   used_book_text: Whether book text extraction was used. false = AI training data only.
    function Documents.getSummaryCache(document_path)
        return ActionCache.get(document_path, ActionCache.SUMMARY_CACHE_KEY)
    end

    --- Save document summary to reusable cache
    --- @param document_path string The document file path
    --- @param result string The summary text
    --- @param progress_decimal number Progress (typically 1.0 for full document)
    --- @param metadata table Optional: { model = "model-name", used_book_text = true/false }
    --- @return boolean success
    function Documents.setSummaryCache(document_path, result, progress_decimal, metadata)
        return ActionCache.set(document_path, ActionCache.SUMMARY_CACHE_KEY, result, progress_decimal, metadata)
    end

    --- Clear X-Ray cache
    --- @param document_path string The document file path
    --- @return boolean success
    function Documents.clearXrayCache(document_path)
        return ActionCache.clear(document_path, ActionCache.XRAY_CACHE_KEY)
    end

    --- Clear document analysis cache
    --- @param document_path string The document file path
    --- @return boolean success
    function Documents.clearAnalyzeCache(document_path)
        return ActionCache.clear(document_path, ActionCache.ANALYZE_CACHE_KEY)
    end

    --- Clear document summary cache
    --- @param document_path string The document file path
    --- @return boolean success
    function Documents.clearSummaryCache(document_path)
        return ActionCache.clear(document_path, ActionCache.SUMMARY_CACHE_KEY)
    end

    return Documents
end
