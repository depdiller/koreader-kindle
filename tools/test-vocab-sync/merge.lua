local context = ...
local DB = context.DB
local expect = context.expect
local fixture = context.fixture
local scratch = context.scratch
local withDatabase = context.withDatabase

local downloaded = scratch .. "/not-downloaded.db"
assert(DB.onSync(DB.path, scratch .. "/no-cache.db", downloaded))
assert(not io.open(downloaded, "rb"), "First sync created a fake download")

local local_path = fixture("local", {
    local_edit = "new local", remote_edit = "base", keep = "local definition", fill = false,
    remote_deleted = "old", both_deleted = "old",
})
local income_path = fixture("remote", {
    local_edit = "base", remote_edit = "new remote", keep = false, fill = "added remotely",
    remote_only = "new word", local_deleted = "old",
})
local cached_path = fixture("cached", {
    local_edit = "base", remote_edit = "base", keep = "local definition", fill = false,
    remote_deleted = "old", local_deleted = "old", both_deleted = "old",
})
assert(DB.onSync(local_path, cached_path, income_path))
expect(local_path, {
    local_edit = "new local", remote_edit = "new remote", keep = "local definition",
    fill = "added remotely", remote_only = "new word",
})

local old_local = fixture("old-local", { legacy = true }, true)
local old_cache = fixture("old-cache", { legacy = true }, true)
local new_remote = fixture("new-remote", { legacy = "downloaded definition" })
assert(DB.onSync(old_local, old_cache, new_remote))
expect(old_local, { legacy = "downloaded definition" })
local old_remote = fixture("old-remote", { legacy = true }, true, true)
assert(DB.onSync(old_local, old_cache, old_remote))
expect(old_local, { legacy = "downloaded definition" })

local conflicts = fixture("conflict-local", { edit = "first definition", will_delete = "keep until sync" })
local conflict_source = fixture("conflict-remote", { edit = "second definition", will_restore = "old" })
local conflict_base = fixture("conflict-cache", {
    edit = "base", will_delete = "keep until sync", will_restore = "old",
})
local ok, word = DB.onSync(conflicts, scratch .. "/no-cache.db", conflict_source)
assert(not ok and word == "edit")
ok, word = DB.onSync(conflicts, conflict_base, conflict_source)
assert(not ok and word == "edit")
expect(conflicts, { edit = "first definition", will_delete = "keep until sync" })
expect(conflict_source, { edit = "second definition", will_restore = "old" })

local write_failure = fixture("sql-failure", { remote_deleted = "use rollback" })
assert(DB.onSync(write_failure, nil, scratch .. "/no-download.db"))
local failure_remote = fixture("sql-failure-remote", { new_word = "never partially copy" })
local failure_base = fixture("sql-failure-cache", { remote_deleted = "use rollback" })
withDatabase(write_failure, function(conn)
    conn:execsql([[
        CREATE TRIGGER reject_note BEFORE INSERT ON vocabulary
        BEGIN SELECT RAISE(FAIL, 'test rejection'); END;
    ]])
end)
assert(not DB.onSync(write_failure, failure_base, failure_remote))
expect(write_failure, { remote_deleted = "use rollback" })

return conflict_source
