local Sharing = {}

function Sharing.trusted(settings)
    local provider = settings.provider
    local trusted_providers = settings.trusted_providers or {}

    if not provider then
        return false
    end

    for _idx, trusted_id in ipairs(trusted_providers) do
        if trusted_id == provider then
            return true
        end
    end
    return false
end

function Sharing.permissions(settings, trusted)
    return {
        highlights = trusted or settings.enable_highlights_sharing == true
            or settings.enable_annotations_sharing == true,
        annotations = trusted or settings.enable_annotations_sharing == true,
        notebook = trusted or settings.enable_notebook_sharing == true,
    }
end

function Sharing.includeXray(xray, action, allowed, text_extraction_allowed)
    -- Dynamic text extraction gate: only require if cache used text (nil/legacy = requires)
    local requires_text = xray.used_book_text ~= false
    local text_ok = not requires_text or text_extraction_allowed
    -- Dynamic highlight gate: only require if cache used highlights
    -- Legacy compat: old caches have used_annotations but no used_highlights field
    local requires_highlights = xray.used_highlights == true
        or (xray.used_highlights == nil and xray.used_annotations == true)
    local highlights_ok = not requires_highlights
        or (allowed.highlights and action.use_highlights)
    -- Dynamic annotation gate: only for NEW caches that explicitly tracked annotations
    -- (old caches used used_annotations to mean highlights, handled above)
    local requires_annotations = xray.used_annotations == true
        and xray.used_highlights ~= nil
    local annotations_ok = not requires_annotations
        or (allowed.annotations and action.use_annotations)
    return text_ok and highlights_ok and annotations_ok
end

function Sharing.unavailable(data, action, allowed, book_text_enabled)
    local unavailable = {}

    -- Book text: check if requested but not available
    if action.use_book_text then
        if not book_text_enabled then
            -- Permission denied
            table.insert(unavailable, "book text (extraction disabled)")
        elseif (not data.book_text or data.book_text == "") and
               (not data.full_document or data.full_document == "") then
            -- Permission granted but no text extracted (could be PDF without text layer, etc.)
            -- Only flag if action likely expected text (has placeholder in prompt)
            local prompt = action.prompt or ""
            if prompt:find("{book_text", 1, true) or prompt:find("{full_document", 1, true) then
                table.insert(unavailable, "book text (none extracted)")
            end
        end
    end

    -- Highlights: check if requested but not available
    if action.use_highlights then
        if not allowed.highlights then
            table.insert(unavailable, "highlights (sharing disabled)")
        elseif not data.highlights or data.highlights == "" then
            table.insert(unavailable, "highlights (none found)")
        end
    end

    -- Annotations: check if requested but degraded or unavailable
    if action.use_annotations or action.use_highlights then
        if data._annotations_degraded then
            -- Using highlights instead of full annotations (either gate blocked)
            if data.annotations and data.annotations ~= "" then
                table.insert(unavailable, "annotations (using highlights only)")
            else
                table.insert(unavailable, "highlights (none found)")
            end
        elseif action.use_annotations then
            -- Full annotations were requested
            if not allowed.highlights and not allowed.annotations then
                table.insert(unavailable, "annotations (sharing disabled)")
            elseif not data.annotations or data.annotations == "" then
                table.insert(unavailable, "annotations (none found)")
            end
        end
    end

    -- Notebook: check if requested but not available
    if action.use_notebook then
        if not allowed.notebook then
            -- Permission denied
            table.insert(unavailable, "notebook (sharing disabled)")
        elseif not data.notebook_content or data.notebook_content == "" then
            -- Permission granted but notebook is empty
            table.insert(unavailable, "notebook (empty)")
        end
    end

    -- Summary cache: check if requested but not available
    if action.use_summary_cache then
        if not data.summary_cache or data.summary_cache == "" then
            table.insert(unavailable, "summary cache (not generated)")
        end
    end
    if #unavailable > 0 then return unavailable end
end

return Sharing
