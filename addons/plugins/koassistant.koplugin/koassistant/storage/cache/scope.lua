return function(ActionCache, Pages)
    local Scope = {}

    --- Find the best X-Ray for the current reading position.
    --- Priority: section in range > main > sole section out of range.
    --- If multiple sections exist with none/multiple in range, returns needs_selection.
    --- @param document_path string The document file path
    --- @param doc table|nil Document object (needed for page position check)
    --- @return table|nil result { entry, key, is_section, label } or { needs_selection=true, sections={...} }
    function Scope.findBestXray(document_path, doc)
        if not document_path then return nil end

        local current_page = Pages.current(doc)
        local sections = ActionCache.getSectionXrays(document_path)
        local main = ActionCache.getXrayCache(document_path)
        local has_main = main and main.result

        -- 1. Check section X-Rays for one covering current page
        if current_page and #sections > 0 then
            local in_range = {}
            for _idx, sec in ipairs(sections) do
                local sp, ep = Pages.range(sec.data, doc)
                if sp and ep and current_page >= sp and current_page <= ep then
                    table.insert(in_range, sec)
                end
            end
            if #in_range == 1 then
                return {
                    entry = in_range[1].data,
                    key = in_range[1].key,
                    is_section = true,
                    label = in_range[1].label,
                }
            elseif #in_range > 1 then
                -- Multiple sections in range: let caller show selection popup
                return { needs_selection = true, sections = in_range }
            end
        end

        -- 2. Fall back to main X-Ray
        if has_main then
            return {
                entry = main,
                key = ActionCache.XRAY_CACHE_KEY,
                is_section = false,
            }
        end

        -- 3. Only section X-Rays, none in range
        if #sections == 1 then
            -- Sole section: use it even out of range (better than nothing)
            return {
                entry = sections[1].data,
                key = sections[1].key,
                is_section = true,
                label = sections[1].label,
            }
        elseif #sections > 1 then
            -- Multiple sections, none in range: let caller show selection popup
            return { needs_selection = true, sections = sections }
        end

        return nil
    end

    --- Find sections matching the current reading position for a given prefix.
    --- @param document_path string The document file path
    --- @param doc table Document object (needed for page position check)
    --- @param prefix string|nil Section prefix (defaults to SECTION_XRAY_PREFIX for backward compat)
    --- @return table Array of matching section entries from getSections()
    function Scope.findMatchingSections(document_path, doc, prefix)
        if not document_path or not doc then return {} end
        local current_page = Pages.current(doc)
        if not current_page then return {} end

        local sections = ActionCache.getSections(document_path, prefix or ActionCache.SECTION_XRAY_PREFIX)
        local matching = {}
        for _idx, sec in ipairs(sections) do
            local sp, ep = Pages.range(sec.data, doc)
            if sp and ep and current_page >= sp and current_page <= ep then
                table.insert(matching, sec)
            end
        end
        return matching
    end

    --- Find the best section artifact covering a given page range (scope).
    --- Used to match an existing section summary/artifact against a user-picked section scope.
    --- Priority: exact match > containing match. Most recent wins ties.
    --- @param document_path string The document file path
    --- @param doc table Document object (needed for xpointer-based page conversion)
    --- @param prefix string Section prefix (e.g., SECTION_PREFIXES.summary)
    --- @param scope_start number Start page of the scope to match
    --- @param scope_end number End page of the scope to match
    --- @return table|nil Best matching section { key, label, data } or nil
    function Scope.findBestSectionForScope(document_path, doc, prefix, scope_start, scope_end)
        if not document_path or not prefix or not scope_start or not scope_end then return nil end
        local sections = ActionCache.getSections(document_path, prefix)
        if #sections == 0 then return nil end

        local best_exact, best_containing
        for _idx, sec in ipairs(sections) do
            local sp, ep = Pages.range(sec.data, doc)
            if sp and ep then
                if sp == scope_start and ep == scope_end then
                    -- Exact match: prefer most recent
                    if not best_exact or (sec.data.timestamp or 0) > (best_exact.data.timestamp or 0) then
                        best_exact = sec
                    end
                elseif sp <= scope_start and ep >= scope_end then
                    -- Containing match: prefer tightest fit (smallest range), then most recent
                    local range = ep - sp
                    if not best_containing then
                        best_containing = sec
                        best_containing._range = range
                    else
                        local prev_range = best_containing._range
                        if range < prev_range or (range == prev_range and (sec.data.timestamp or 0) > (best_containing.data.timestamp or 0)) then
                            best_containing = sec
                            best_containing._range = range
                        end
                    end
                end
            end
        end

        local result = best_exact or best_containing
        if result then
            result._range = nil  -- clean up temporary field
        end
        return result
    end

    return Scope
end
