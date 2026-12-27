local _ = require("koassistant_gettext")

return function(ActionCache, store, ARTIFACT_KEYS, ARTIFACT_NAMES)
    local Artifacts = {}

    -- Artifact keys that are per-action caches (vs document-level caches)
    local PER_ACTION_ARTIFACTS = {
        recap = true, xray_simple = true, book_info = true, analyze_highlights = true,
        key_arguments = true, discussion_questions = true, generate_quiz = true, extract_insights = true,
    }

    --- Get available artifacts for a document file.
    --- Central source of truth for discovering cached artifacts.
    --- @param document_path string The document file path
    --- @param exclude_key string|nil Optional artifact key to exclude (e.g. "_xray_cache" when viewing X-Ray)
    --- @param doc table|nil Document object — when provided, section X-Rays covering the current page are promoted to top-level entries
    --- @return table Array of { name, key, data, is_per_action } entries
    function Artifacts.getAvailableArtifacts(document_path, exclude_key, doc)
        if not document_path then return {} end
        local cache = store.load(document_path)
        local available = {}
        for _idx, key in ipairs(ARTIFACT_KEYS) do
            if key ~= exclude_key then
                local entry = ActionCache.get(document_path, key, cache)
                if entry and entry.result then
                    table.insert(available, {
                        name = ARTIFACT_NAMES[key] or key,
                        key = key,
                        data = entry,
                        is_per_action = PER_ACTION_ARTIFACTS[key] or false,
                    })
                end
            end
        end
        -- Add section X-Ray entries as a group (no position-based promotion here;
        -- surfacing is done in the action popups themselves)
        local sections = ActionCache.getSections(document_path, ActionCache.SECTION_XRAY_PREFIX, cache)
        if #sections > 0 then
            local count = #sections
            if exclude_key then
                for _idx, sec in ipairs(sections) do
                    if sec.key == exclude_key then
                        count = count - 1
                        break
                    end
                end
            end
            if count > 0 then
                table.insert(available, {
                    name = string.format(_("View Section X-Rays (%d)"), count),
                    key = "_xray_sections",
                    data = sections,
                    is_section_xray_group = true,
                    is_section_group = true,
                    section_type = "xray",
                    _excluded_section_key = exclude_key,
                })
            end
        end
        -- Add non-X-Ray section groups
        local other_section_types = { "summary", "analyze", "key_arguments",
            "discussion_questions", "generate_quiz", "extract_insights" }
        for _idx, sec_type in ipairs(other_section_types) do
            local prefix = ActionCache.SECTION_PREFIXES[sec_type]
            if prefix then
                local type_sections = ActionCache.getSections(document_path, prefix, cache)
                if #type_sections > 0 then
                    local type_count = #type_sections
                    if exclude_key then
                        for _idx2, sec in ipairs(type_sections) do
                            if sec.key == exclude_key then
                                type_count = type_count - 1
                                break
                            end
                        end
                    end
                    if type_count > 0 then
                        table.insert(available, {
                            name = string.format("%s (%d)", ActionCache.SECTION_GROUP_NAMES[sec_type] or sec_type, type_count),
                            key = "_" .. sec_type .. "_sections",
                            data = type_sections,
                            is_section_group = true,
                            section_type = sec_type,
                            _excluded_section_key = exclude_key,
                        })
                    end
                end
            end
        end
        -- Add wiki entries group if any exist
        local wikis = ActionCache.getWikiEntries(document_path, cache)
        if #wikis > 0 then
            table.insert(available, {
                name = string.format(_("AI Wiki Entries (%d)"), #wikis),
                key = "_wiki_entries",
                data = wikis,
                is_wiki_group = true,
            })
        end
        return available
    end

    --- Get available artifacts + pinned artifacts for a document.
    --- Combines cached artifacts from getAvailableArtifacts() with pinned artifacts from PinnedManager.
    --- Pinned entries have is_pinned=true flag for caller to handle differently.
    --- @param document_path string The document file path
    --- @param exclude_key string|nil Optional artifact key to exclude
    --- @param doc table|nil Document object — passed through to getAvailableArtifacts for section promotion
    --- @return table Array of entries (cached + pinned)
    function Artifacts.getAvailableArtifactsWithPinned(document_path, exclude_key, doc)
        local artifacts = ActionCache.getAvailableArtifacts(document_path, exclude_key, doc)
        if not document_path then return artifacts end

        local ok, PinnedManager = pcall(require, "koassistant_pinned_manager")
        if not ok or not PinnedManager then return artifacts end

        local pinned = PinnedManager.getPinnedForDocument(document_path)
        if #pinned > 0 then
            table.insert(artifacts, {
                name = string.format(_("Pinned Artifacts (%d)"), #pinned),
                key = "_pinned_artifacts",
                data = pinned,
                is_pinned_group = true,
            })
        end

        return artifacts
    end

    return Artifacts
end
