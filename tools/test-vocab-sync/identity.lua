local context = ...
local DB = context.DB
local expect = context.expect
local fixture = context.fixture
local notes = context.notes
local reader = context.reader
local ReaderUI = context.ReaderUI
local readFile = context.readFile
local scratch = context.scratch
local selection = context.selection
local withDatabase = context.withDatabase
local writeFile = context.writeFile

local function withSource(path, values)
    withDatabase(path, function(conn)
        conn:exec("ALTER TABLE vocabulary ADD COLUMN source TEXT")
        local stmt = conn:prepare("UPDATE vocabulary SET source = ? WHERE word = ?")
        for word, source in pairs(values) do
            stmt:bind(source, word):step()
            stmt:clearbind():reset()
        end
        stmt:close()
    end)
    return path
end
local all = { edited = "base note", no_remote_note = "local definition", fill = false }
local anchored_local = withSource(fixture("anchored-local", all),
    { edited = "base source", no_remote_note = "local source", fill = "word-only source" })
local anchored_base = withSource(fixture("anchored-base", all),
    { edited = "base source", no_remote_note = "local source", fill = "word-only source" })
local anchored_remote = withSource(fixture("anchored-remote",
    { edited = "remote note", no_remote_note = false, fill = "first definition" }),
    { edited = "remote source", no_remote_note = "unpaired source", fill = "defined source" })
assert(DB.onSync(anchored_local, anchored_base, anchored_remote))
expect(anchored_local, { edited = "remote note", no_remote_note = "local definition", fill = "first definition" })
withDatabase(anchored_local, function(conn)
    assert(conn:rowexec("SELECT source FROM vocabulary WHERE word='edited'") == "remote source")
    assert(conn:rowexec("SELECT source FROM vocabulary WHERE word='no_remote_note'") == "local source")
    assert(conn:rowexec("SELECT source FROM vocabulary WHERE word='fill'") == "defined source")
end)
local conflicting_remote = withSource(fixture("conflicting-source", {edited = "remote note"}), {edited = "diverged source"})
local sync_ok = DB.onSync(anchored_local, anchored_base, conflicting_remote)
assert(not sync_ok, "Simultaneous changes to a definition's source were silently merged")

local shared_word, shared_note = "shared", "unchanged definition"
local same_note = { [shared_word] = shared_note }
local other_reader = {
    document = { file = "/other.epub", isXPointerInDocument = function(_, pos) return pos == "/fixture" end },
    rolling = true, doc_props = { title = "Other book" },
}
ReaderUI.init(other_reader)
local local_anchor = notes.capture(shared_word, shared_note, reader, selection)
local remote_anchor = notes.capture(shared_word, shared_note, other_reader, selection)
assert(local_anchor.source and remote_anchor.source and local_anchor.source ~= remote_anchor.source)
local legacy_source_base = fixture("legacy-source-base", same_note)
local legacy_source_local = withSource(fixture("legacy-source-local", same_note), { [shared_word] = local_anchor.source })
local legacy_source_remote = withSource(fixture("legacy-source-remote", same_note), { [shared_word] = remote_anchor.source })
local local_before = readFile(legacy_source_local)
local cache_before = readFile(legacy_source_base)
local remote_before = readFile(legacy_source_remote)
assert(not DB.onSync(legacy_source_local, legacy_source_base, legacy_source_remote),
    "Two different book sources silently synced against a legacy source-less cache")
assert(readFile(legacy_source_local) == local_before and readFile(legacy_source_base) == cache_before
    and readFile(legacy_source_remote) == remote_before, "Failed source merge changed an input")

-- Identifier migration preserves old keys, but new instances of the same word travel independently.
do
    local spelling = "lead"
    local legacy_local = fixture("id-migration-local", { [spelling] = "legacy definition" })
    local legacy_remote = fixture("id-migration-remote", { [spelling] = "legacy definition" })
    local legacy_base = fixture("id-migration-base", { [spelling] = "legacy definition" })
    assert(DB.onSync(legacy_local, legacy_base, legacy_remote))
    assert(DB.onSync(legacy_remote, legacy_base, legacy_local))
    local function leadId(path)
        return withDatabase(path, function(conn)
            return conn:rowexec("SELECT id FROM vocabulary WHERE word = 'lead'")
        end)
    end
    local legacy_id = leadId(legacy_local)
    assert(legacy_id == "legacy:5:6C656164" and leadId(legacy_remote) == legacy_id)
    local function insert(path, note, source, kind, definition_word)
        return withDatabase(path, function(conn)
            local stmt = conn:prepare([[
                INSERT INTO vocabulary (word, title_id, create_time, due_time, note, source, definition_kind, definition_word)
                VALUES ('lead', 1, 25, 50, ?, ?, ?, ?) RETURNING id
            ]])
            local row = stmt:bind(note, source, kind, definition_word):step()
            stmt:close()
            return row[1]
        end)
    end
    local local_id = insert(legacy_local, "to guide", "local passage", "dictionary", "lead")
    local remote_id = insert(legacy_remote, "a metal", "remote passage", "dictionary", "lead")
    assert(local_id:match("^[0-9a-f]+$") and #local_id == 32 and local_id ~= remote_id)
    assert(DB.onSync(legacy_local, legacy_base, legacy_remote))
    local function cards(path)
        return withDatabase(path, function(conn)
            return conn:exec("SELECT id, note, source, definition_kind, definition_word, due_time FROM vocabulary ORDER BY id")
        end)
    end
    local merged = cards(legacy_local)
    assert(#merged.id == 3 and merged.id[3] == legacy_id, "Same-spelling cards shared an identity")

    local shared = scratch .. "/id-migration-shared.db"
    local function seedPeers()
        local snapshot = readFile(legacy_local)
        writeFile(shared, snapshot)
        writeFile(legacy_remote, snapshot)
    end
    seedPeers()
    local function change(path, sql, card_id)
        withDatabase(path, function(conn)
            local stmt = conn:prepare(sql)
            stmt:bind(card_id):step()
            stmt:close()
        end)
    end
    change(legacy_local, "UPDATE vocabulary SET due_time = 80 WHERE id = ?", local_id)
    change(legacy_remote, "UPDATE vocabulary SET due_time = 90 WHERE id = ?", remote_id)
    change(legacy_remote, "UPDATE vocabulary SET note = 'a metallic element', source = 'new passage',"
        .. " definition_kind = 'ai', definition_word = 'lead metal' WHERE id = ?", remote_id)
    assert(DB.onSync(legacy_local, shared, legacy_remote))
    local function testCard(path, card_id, note, source, kind, definition_word, due_time)
        local result = cards(path)
        for i, id in ipairs(result.id) do
            if id == card_id then
                assert(result.note[i] == note and result.source[i] == source and result.definition_kind[i] == kind
                    and result.definition_word[i] == definition_word and tonumber(result.due_time[i]) == due_time,
                    "An edit from another card leaked into " .. card_id)
                return
            end
        end
        error("Missing card " .. card_id)
    end
    testCard(legacy_local, local_id, "to guide", "local passage", "dictionary", "lead", 80)
    testCard(legacy_local, remote_id, "a metallic element", "new passage", "ai", "lead metal", 90)

    seedPeers()
    change(legacy_local, "UPDATE vocabulary SET note = 'different definition' WHERE id = ?", remote_id)
    change(legacy_remote, "UPDATE vocabulary SET definition_word = 'other headword', source = 'other passage' WHERE id = ?", remote_id)
    local before, before_remote = readFile(legacy_local), readFile(legacy_remote)
    local synced, conflict = DB.onSync(legacy_local, shared, legacy_remote)
    assert(not synced and conflict == spelling, "Concurrent definition and provenance changes silently combined")
    assert(readFile(legacy_local) == before and readFile(legacy_remote) == before_remote, "Conflicting sync changed an input")
    writeFile(legacy_local, readFile(shared))
    writeFile(legacy_remote, readFile(shared))

    change(legacy_local, "DELETE FROM vocabulary WHERE id = ?", local_id)
    local new_id = insert(legacy_local, "to be in front", "later in the book", "dictionary", "lead")
    assert(new_id ~= local_id and DB.onSync(legacy_remote, shared, legacy_local))
    merged = cards(legacy_remote)
    assert(#merged.id == 3, "Deleting and recreating a same-spelling card affected a sibling")
    for _, id in ipairs(merged.id) do assert(id ~= local_id, "The removed card was resurrected") end
    testCard(legacy_remote, new_id, "to be in front", "later in the book", "dictionary", "lead", 50)
    testCard(legacy_remote, remote_id, "a metallic element", "new passage", "ai", "lead metal", 90)

    local downgrade = fixture("id-migration-downgrade", { [spelling] = "legacy definition" })
    local before_downgrade = readFile(legacy_remote)
    local downloaded, _, kind = DB.onSync(legacy_remote, shared, downgrade)
    assert(not downloaded and kind == "legacy", "A legacy upload could erase cards after a confirmed ID-based sync")
    assert(readFile(legacy_remote) == before_downgrade, "Rejecting a downgrade changed the local database")
end
