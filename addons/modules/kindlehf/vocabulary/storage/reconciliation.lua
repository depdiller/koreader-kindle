-- Three-way merge rules expressed as SQL. No database or filesystem access.
local Rules = {}

local function definitionTuple(side, has_metadata)
    return has_metadata and ("(" .. side .. ".note, " .. side .. ".definition_kind, "
        .. side .. ".definition_word)") or side .. ".note"
end

function Rules.definitionConflict(incoming_columns, cached_columns)
    if not incoming_columns.note then return end
    local has_metadata = incoming_columns.definition_kind and incoming_columns.definition_word
    local existing_note = definitionTuple("existing", has_metadata)
    local incoming_note = definitionTuple("incoming", has_metadata)
    local query = [[SELECT existing.word FROM main.vocabulary AS existing
        JOIN incoming_vocabulary AS incoming ON existing.id = incoming.id]]
    if cached_columns.note then
        query = query .. " LEFT JOIN cached_vocabulary AS base ON base.id = existing.id"
    end
    query = query .. " WHERE existing.note IS NOT NULL AND incoming.note IS NOT NULL AND ("
    local base_note = definitionTuple("base", has_metadata)
    local definitions_diverge = existing_note .. " IS NOT " .. incoming_note
    if cached_columns.note then
        definitions_diverge = definitions_diverge .. " AND " .. base_note .. " IS NOT " .. existing_note
            .. " AND " .. base_note .. " IS NOT " .. incoming_note
    end
    query = query .. "(" .. definitions_diverge .. ")"

    if incoming_columns.source then
        local sources_diverge = "existing.source IS NOT NULL AND incoming.source IS NOT NULL AND existing.source IS NOT incoming.source"
        -- A legacy cache that did not have a source cannot resolve different explicit sources.
        if cached_columns.source then
            sources_diverge = sources_diverge .. " AND NOT (" .. base_note .. " IS " .. existing_note
                .. " AND base.source IS existing.source) AND NOT (" .. base_note .. " IS " .. incoming_note
                .. " AND base.source IS incoming.source)"
        end
        query = query .. " OR (" .. sources_diverge .. ")"
    end
    return query .. ") ORDER BY existing.word, existing.id LIMIT 1"
end

local schedule_columns = { "create_time", "review_time", "due_time", "review_count", "streak_count" }
local function scheduleTuple(side)
    return "(" .. side .. "." .. table.concat(schedule_columns, ", " .. side .. ".") .. ")"
end

-- Only staged v2 snapshots carry a sync lineage. It identifies no device.
Rules.guard = "kindlehf_sync_v2_guard"

local groups = [[
    SELECT card.word FROM cached_vocabulary AS base
    JOIN main.vocabulary AS card ON card.id = base.id
    LEFT JOIN main.title AS local_group ON local_group.id = card.title_id
    LEFT JOIN incoming_vocabulary AS incoming ON incoming.id = base.id
]]
local firstCard = " ORDER BY card.word, card.id LIMIT 1"
-- A missing legacy name is unknown, not an edit. NULL never satisfies <>.
Rules.groupConflict = groups .. [[
    WHERE local_group.name <> base.book_title AND incoming.book_title <> base.book_title
        AND local_group.name <> incoming.book_title
]] .. firstCard
Rules.unguardedChange = groups .. [[
    WHERE incoming.id IS NULL OR (incoming.book_title <> base.book_title
        AND local_group.name IS NOT incoming.book_title)
]] .. firstCard

-- Keep an independent local move when the peer still has the old name.
-- Rename in place only when the entire local group moved to one unused name.
-- Keep the filter when a shared card still points to the same book.
Rules.resolveGroups = [[
    UPDATE incoming_vocabulary AS incoming SET book_title = local_group.name
    FROM cached_vocabulary AS base
    JOIN main.vocabulary AS card ON card.id = base.id
    JOIN main.title AS local_group ON local_group.id = card.title_id
    WHERE incoming.id = base.id AND incoming.book_title = base.book_title
        AND local_group.name <> base.book_title;
    WITH renames AS (
        SELECT card.title_id, MIN(incoming.book_title) AS name
        FROM main.vocabulary AS card JOIN main.title AS t ON t.id = card.title_id
        LEFT JOIN cached_vocabulary AS base ON base.id = card.id AND base.book_title = t.name
        LEFT JOIN incoming_vocabulary AS incoming ON incoming.id = base.id AND incoming.book_title <> base.book_title
        GROUP BY card.title_id
        HAVING COUNT(*) = COUNT(incoming.book_title) AND MIN(incoming.book_title) = MAX(incoming.book_title)
            AND MAX(CASE WHEN incoming.source IS base.source THEN 1
                WHEN incoming.id IS NOT NULL THEN vocab_same_book(base.source, incoming.source) END)
    ), unique_names AS (
        SELECT name, MIN(title_id) AS id FROM renames GROUP BY name HAVING COUNT(*) = 1
    )
    UPDATE main.title AS local_group SET name = choice.name FROM unique_names AS choice
    WHERE local_group.id = choice.id AND NOT EXISTS (SELECT 1 FROM main.title WHERE name = choice.name)
        AND local_group.name NOT IN (SELECT book_title FROM incoming_vocabulary WHERE book_title IS NOT NULL)
]]

-- Deletion propagates only while the other copy still agrees with the
-- confirmed ancestor. Only v2 distinguishes an ungrouped card from a missing legacy title.
function Rules.deletionConflict(vocabulary_fields, survivor, missing, has_card_ids)
    local function content(side)
        local fields = {}
        for _, name in ipairs(vocabulary_fields) do
            if name ~= "title_id" and name ~= "id" then fields[#fields + 1] = side .. "." .. name end
        end
        return "(" .. table.concat(fields, ", ") .. ")"
    end
    local group = survivor == "main.vocabulary"
        and "(SELECT name FROM main.title WHERE id = card.title_id)" or "card.book_title"
    return "SELECT card.word FROM cached_vocabulary AS base "
        .. "JOIN " .. survivor .. " AS card ON card.id = base.id "
        .. "LEFT JOIN " .. missing .. " AS gone ON gone.id = base.id "
        .. "WHERE gone.id IS NULL AND (" .. content("card") .. " IS NOT " .. content("base")
        .. " OR " .. group .. (has_card_ids and " IS NOT " or " <> ") .. "base.book_title)"
        .. firstCard
end

function Rules.schedules(cached)
    local base_join, local_is_base, remote_is_base = "", "false", "false"
    local local_schedule, remote_schedule = scheduleTuple("existing"), scheduleTuple("incoming")
    if cached then
        base_join = " LEFT JOIN cached_vocabulary AS base ON base.id = incoming.id"
        local base_schedule = scheduleTuple("base")
        local_is_base = local_schedule .. " IS " .. base_schedule
        remote_is_base = remote_schedule .. " IS " .. base_schedule
    end

    local conflict = [[
        SELECT incoming.word FROM incoming_vocabulary AS incoming
        JOIN main.vocabulary AS existing ON existing.id = incoming.id
    ]] .. base_join .. " WHERE " .. local_schedule .. " IS NOT " .. remote_schedule
        .. " AND NOT (" .. local_is_base .. " OR " .. remote_is_base .. ")"
        .. " ORDER BY incoming.word, incoming.id LIMIT 1"

    local fields = {}
    local keep_local = "existing.id IS NOT NULL AND " .. remote_is_base
    for _, column in ipairs(schedule_columns) do
        fields[#fields + 1] = "CASE WHEN " .. keep_local
            .. " THEN existing." .. column .. " ELSE incoming." .. column .. " END"
    end
    return conflict, table.concat(fields, ", "), base_join
end

local function definitionUpdates(incoming_columns, cached_columns)
    local has_metadata = incoming_columns.definition_kind and incoming_columns.definition_word
    local local_note = definitionTuple("vocabulary", has_metadata)
    local incoming_note = definitionTuple("excluded", has_metadata)
    local base_note = definitionTuple("base", has_metadata)
    local unchanged = cached_columns.note and (" OR EXISTS (SELECT 1 FROM cached_vocabulary AS base WHERE "
        .. "base.id = vocabulary.id AND " .. base_note .. " IS " .. local_note .. ")") or ""
    local use_note = "vocabulary.note IS NULL" .. unchanged
    local use_source = "false"
    if incoming_columns.source then
        local source_unchanged = cached_columns.source and (" OR EXISTS (SELECT 1 FROM cached_vocabulary AS base WHERE "
            .. "base.id = vocabulary.id AND " .. base_note .. " IS " .. local_note .. " AND base.source IS vocabulary.source)") or unchanged
        use_source = "excluded.source IS NOT NULL AND (excluded.note IS NOT NULL OR vocabulary.note IS NULL) AND ("
            .. "vocabulary.note IS NULL OR (" .. incoming_note .. " IS " .. local_note .. " AND vocabulary.source IS NULL)"
            .. source_unchanged .. ")"
        use_note = "(excluded.source IS NULL AND (" .. use_note .. ")) OR (" .. use_source .. ")"
    end
    use_note = "excluded.note IS NOT NULL AND (" .. use_note .. ")"
    local use_metadata = use_note
    if not has_metadata then
        -- A legacy copy supplies no new metadata. Discard old description of a different definition.
        use_metadata = use_metadata .. " AND excluded.note IS NOT vocabulary.note"
    end
    return use_note, use_source, use_metadata
end

function Rules.merge(incoming_columns, cached_columns, schedule, base_join, cached)
    local use_note, use_source, use_metadata = definitionUpdates(incoming_columns, cached_columns)
    local schedule_fields = table.concat(schedule_columns, ", ")
    local updates = {
        "(" .. schedule_fields .. ") = " .. scheduleTuple("excluded"),
        "note = CASE WHEN " .. use_note .. " THEN excluded.note ELSE vocabulary.note END",
        "source = CASE WHEN " .. use_source .. " THEN excluded.source ELSE vocabulary.source END",
    }
    for _, field in ipairs({ "definition_kind", "definition_word" }) do
        updates[#updates + 1] = field .. " = CASE WHEN " .. use_metadata
            .. " THEN excluded." .. field .. " ELSE vocabulary." .. field .. " END"
    end
    -- Only a named ancestor allows resolving the group independently of the passage.
    local resolved = cached and [[WHEN EXISTS (SELECT 1 FROM cached_vocabulary AS base
        WHERE base.id = vocabulary.id AND base.book_title IS NOT NULL)
        THEN COALESCE(excluded.title_id, vocabulary.title_id) ]] or ""
    updates[#updates + 1] = "title_id = CASE " .. resolved .. "WHEN " .. use_source .. [[ THEN excluded.title_id
        WHEN vocabulary.source IS NOT NULL THEN vocabulary.title_id
        ELSE COALESCE(excluded.title_id, vocabulary.title_id) END]]
    for _, field in ipairs({ "prev_context", "next_context", "highlight" }) do
        updates[#updates + 1] = field .. " = CASE WHEN " .. use_source .. " THEN excluded." .. field
            .. " WHEN vocabulary.source IS NOT NULL THEN vocabulary." .. field
            .. " ELSE COALESCE(excluded." .. field .. ", vocabulary." .. field .. ") END"
    end
    local where_clause = cached and "existing.id IS NOT NULL OR base.id IS NULL" or "true"
    return [[
        INSERT INTO vocabulary (id, word, ]] .. schedule_fields .. [[, prev_context, next_context, title_id, highlight,
            note, source, definition_kind, definition_word)
        SELECT incoming.id, incoming.word, ]] .. schedule .. [[, incoming.prev_context, incoming.next_context,
            incoming.title_id, incoming.highlight, incoming.note, incoming.source, incoming.definition_kind, incoming.definition_word
        FROM incoming_vocabulary AS incoming
        LEFT JOIN main.vocabulary AS existing ON existing.id = incoming.id
    ]] .. base_join .. " WHERE " .. where_clause .. " ON CONFLICT(id) DO UPDATE SET " .. table.concat(updates, ", ")
end

return Rules
