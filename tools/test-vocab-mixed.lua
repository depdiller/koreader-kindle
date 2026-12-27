-- Runs in separate LuaJIT processes against the old and new exact archive modules.
local fixture = ...
local read, write, db = fixture.readFile, fixture.writeFile, fixture.withDatabase

local function edit(path, sql)
    db(path, function(conn) conn:exec(sql) end)
end

local function newFolder(path)
    assert(fixture.ffi.C.mkdir(path, 0x1C0) == 0)
    return path
end

local function peerRound(path, remote, expected)
    local counts = fixture.transport(path, { {
        remote = remote, upload_status = 204, expected = expected,
        on_upload = function(staged) write(remote, read(staged)) end,
    } })
    assert(fixture.run(path))
    local gets, puts = counts()
    assert(gets == 1 and puts == 1)
    fixture.expect(path, expected)
    fixture.expect(remote, expected)
    return counts
end

for _, failure in ipairs({ "commit", "rename" }) do
    local work = fixture.shared .. "/" .. failure
    local modern = work .. "/modern/vocabulary_builder.sqlite3"
    local legacy = work .. "/legacy/vocabulary_builder.sqlite3"
    local remote = work .. "/remote.db"
    local original_words = { origin = "the old definition" }
    local expected = { origin = "the old definition", local_word = "saved locally", remote_word = "saved remotely" }
    local function stage(name)
        return work .. "/" .. name .. ".db"
    end

    if fixture.mode == "seed" then
        newFolder(work)
        newFolder(work .. "/legacy")
        newFolder(work .. "/modern")
        local input = fixture.fixture(failure .. "-old-client", original_words)
        edit(input, [[ BEGIN;
            ALTER TABLE vocabulary ADD COLUMN source TEXT;
            UPDATE vocabulary SET source='old source' WHERE word='origin';
            COMMIT; ]])
        local seed = read(input)
        write(legacy, seed)
        write(remote, seed)
        fixture.seedCache(legacy, remote)
        assert(not fixture.hasTargetMarker(legacy .. ".sync"), "Legacy peer unexpectedly created a new target record")
        write(modern, read(legacy))
        write(modern .. ".sync", read(legacy .. ".sync"))
        edit(modern, [[
            PRAGMA journal_mode=WAL;
            INSERT INTO vocabulary (word,title_id,create_time,due_time,note,source)
            VALUES ('local_word',1,21,51,'saved locally','local source');
        ]])
        edit(remote, [[
            INSERT INTO vocabulary (word,title_id,create_time,due_time,note,source)
            VALUES ('remote_word',1,22,52,'saved remotely','remote source');
        ]])
        print(failure .. "\tlegacy-seeded")

    elseif fixture.mode == "recover" then
        local accepted, interrupted = false, false
        local before, ancestor = read(modern), read(modern .. ".sync")
        local counts = fixture.transport(modern, { {
            remote = remote, upload_status = 204, expected = expected,
            on_upload = function(staged)
                local uploaded = read(staged)
                write(remote, uploaded)
                write(stage("accepted"), uploaded)
                accepted = true
            end,
        } })
        local rename, open = os.rename, fixture.sqlite.open
        if failure == "rename" then
            os.rename = function(from, to)
                if accepted and to == modern .. ".sync" then
                    interrupted = true
                    return nil, "injected publishing rename failure"
                end
                return rename(from, to)
            end
        else
            fixture.sqlite.open = function(path, mode)
                local conn = open(path, mode)
                if path == modern and mode == "rw" then
                    return setmetatable({
                        exec = function(_, statement, ...)
                            if accepted and statement == "COMMIT" then
                                interrupted = true
                                error("injected local COMMIT failure")
                            end
                            return conn:exec(statement, ...)
                        end,
                    }, {
                        __index = function(_, key)
                            local member = conn[key]
                            if type(member) == "function" then
                                return function(_, ...) return member(conn, ...) end
                            end
                            return member
                        end,
                    })
                end
                return conn
            end
        end
        local ran, success = pcall(fixture.run, modern)
        os.rename, fixture.sqlite.open = rename, open
        assert(ran and not success and accepted and interrupted, "Fault did not follow an accepted upload: "
            .. tostring(ran) .. "," .. tostring(success) .. "," .. tostring(accepted) .. "," .. tostring(interrupted)
            .. ": " .. table.concat(fixture.warnings, " / "))
        local gets, puts = counts()
        assert(gets == 1 and puts == 1)
        assert(read(modern .. ".sync") == ancestor, "An incomplete publish replaced the original ancestor")
        assert(not io.open(modern .. ".sync-stage/original", "rb"))
        fixture.expect(remote, expected)
        if failure == "commit" then
            assert(read(modern) == before, "A failed COMMIT changed the live database")
            fixture.expect(modern, { origin = original_words.origin, local_word = expected.local_word })
        else
            fixture.expect(modern, expected)
        end
        db(modern, function(conn)
            conn:exec("PRAGMA wal_checkpoint(TRUNCATE)")
        end)
        write(stage("local-after-failure"), read(modern))
        write(stage("ancestor-after-failure"), read(modern .. ".sync"))
        peerRound(modern, remote, expected)
        assert(not fixture.hasTargetMarker(remote), "A target marker escaped into the remote database")
        print(failure .. "\taccepted-then-failed\t" .. gets .. "\t" .. puts)
        print(failure .. "\trecovered\t1\t1")

    elseif fixture.mode == "consume" then
        peerRound(legacy, remote, expected)
        peerRound(legacy, remote, expected)
        assert(not fixture.hasTargetMarker(legacy .. ".sync"))
        print(failure .. "\tlegacy-peer-converged\t1\t1")
        print(failure .. "\tlegacy-peer-idempotent\t1\t1")
    else
        error("Unknown mixed version scenario")
    end
end
