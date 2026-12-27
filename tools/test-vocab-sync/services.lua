local ffi = require("ffi")
local JSON = require("json")

local context = ...
local basename = context.basename
local expect = context.expect
local fixture = context.fixture
local http = context.http
local not_found = context.not_found
local path_conflict = context.path_conflict
local readFile = context.readFile
local refresh_dropbox = context.refresh_dropbox
local requestBody = context.requestBody
local response = context.response
local run = context.run
local scratch = context.scratch
local server = context.server
local warnings = context.warnings
local withDatabase = context.withDatabase
local writeFile = context.writeFile

for _, target in ipairs({ server, refresh_dropbox }) do
    local is_dropbox = target.type == "dropbox"
    local device_a = fixture(target.type .. "-device-a", { apple = "A" })
    local device_b = fixture(target.type .. "-device-b", { banana = "B" })
    local remote_file = scratch .. "/" .. target.type .. "-server.db"
    local remote_name = "vocabulary_builder-v2.sqlite3"
    local legacy_file = fixture(target.type .. "-server-legacy", { shared = "Shared definition" })
    local legacy_bytes = readFile(legacy_file)
    local revision, reads, legacy_reads, writes = 0, 0, 0, {}
    local legacy_status = 200
    local function seedLegacyCache(device, expected)
        local cache = device .. ".sync"
        writeFile(cache, readFile(fixture(target.type .. "-legacy-cache", expected)))
        local fields = { target.type, target.address or "", target.url, target.username or "", basename(device) }
        if is_dropbox then fields[#fields + 1] = target.password end
        withDatabase(cache, function(conn)
            conn:exec("CREATE TABLE kindlehf_sync_target (target TEXT PRIMARY KEY NOT NULL)")
            local stmt = conn:prepare("INSERT INTO kindlehf_sync_target VALUES (?)")
            stmt:bind(require("ffi/sha2").sha256(JSON.encode(fields))):step()
            stmt:close()
        end)
        os.remove(scratch .. "/" .. target.type .. "-legacy-cache.db")
    end
    local uploading_device = "A"
    local oauth_requests, access_tokens = 0, {}
    local function rev()
        return ("%09x"):format(revision)
    end
    http.request = function(request)
        local args, path
        if is_dropbox then
            if request.url == "https://api.dropbox.com/oauth2/token" then
                assert(request.method == "POST")
                assert(request.headers["Authorization"] == "Basic " .. require("ffi/sha2").bin_to_base64(target.address))
                assert(requestBody(request) == "grant_type=refresh_token&refresh_token=fixture-refresh")
                oauth_requests = oauth_requests + 1
                access_tokens[uploading_device] = "fixture-access-" .. oauth_requests
                return response(request, 200, nil, JSON.encode{ access_token = access_tokens[uploading_device] })
            end
            assert(request.headers["Authorization"] == "Bearer " .. access_tokens[uploading_device])
            assert(not request.headers["Dropbox-API-Arg"], "non-ASCII Dropbox path was passed in a header")
            local encoded_args = assert(request.url:match("%?arg=(.+)$"))
            assert(not encoded_args:find("[^%z\1-\127]"))
            args = JSON.decode(require("socket.url").unescape(encoded_args))
            path = assert(args.path:match("^/книги/(.+)$"))
        else
            path = assert(request.url:match("^https://fixture%.invalid/books/(.+)$"))
            assert(request.user == "reader" and request.password == "secret")
        end
        if path == basename(device_a) then
            assert(request.method == "GET", "The upgraded client wrote into the legacy cloud file")
            legacy_reads = legacy_reads + 1
            return response(request, legacy_status, nil, legacy_status == 200 and legacy_bytes or "legacy unavailable")
        end
        assert(path == remote_name, "Sync used an unexpected remote filename")
        if request.method == "GET" then
            reads = reads + 1
            if revision == 0 then
                return response(request, is_dropbox and 409 or 404, nil, is_dropbox and not_found or "missing")
            end
            local headers = is_dropbox and { ["dropbox-api-result"] = JSON.encode{ rev = rev() } }
                or { etag = '"' .. rev() .. '"' }
            return response(request, 200, headers, readFile(remote_file))
        end

        local body = requestBody(request)
        local create_only
        if is_dropbox then
            assert(request.method == "POST" and request.url:match("/files/upload%?"))
            assert(args.autorename == false and args.strict_conflict == true and not request.headers["If-Match"])
            create_only = args.mode == "add"
            if not create_only then assert(args.mode[".tag"] == "update" and args.mode.update == rev()) end
        else
            assert(request.method == "PUT")
            create_only = request.headers["If-None-Match"] == "*"
            assert(request.headers["If-Match"] == (not create_only and '"' .. rev() .. '"' or nil))
        end
        if create_only and uploading_device == "A" and revision == 0 then
            uploading_device = "B"
            assert(run(device_b, nil, target, remote_name), target.type .. " winning first sync failed")
            uploading_device = "A"
        end
        if create_only and revision > 0 then
            local code = is_dropbox and 409 or 412
            writes[#writes + 1] = { uploading_device, code, create_only }
            assert(not io.open(device_a .. ".sync", "rb"))
            expect(device_a, { apple = "A" })
            return response(request, code, nil, is_dropbox and path_conflict or "already present")
        end
        revision = revision + 1
        writeFile(remote_file, body)
        writes[#writes + 1] = { uploading_device, 200, create_only }
        return response(request, 200)
    end
    -- Give the databases separately located files with the same remote basename.
    local second_directory = scratch .. "/" .. target.type .. "-second"
    assert(ffi.C.mkdir(second_directory, 0x1C0) == 0)
    local second_file = second_directory .. "/" .. basename(device_a)
    assert(os.rename(device_b, second_file))
    device_b = second_file
    seedLegacyCache(device_b, { shared = "Shared definition", deleted = "Deleted from the old cloud" })
    withDatabase(device_b, function(conn)
        conn:exec([[INSERT INTO vocabulary (word, title_id, create_time, due_time, note)
            VALUES ('shared', 1, 5, 50, 'Edited on the upgraded device'), ('deleted', 1, 5, 50, 'Deleted from the old cloud')]])
    end)
    -- Unavailable legacy data should leave the new location and local files untouched.
    legacy_status = 503
    local original_a = readFile(device_a)
    assert(not run(device_a, nil, target, remote_name) and #writes == 0 and readFile(device_a) == original_a)
    reads, legacy_reads, oauth_requests = 0, 0, 0
    legacy_status = 200
    assert(run(device_a, nil, target, remote_name), target.type .. " conflicted first sync failed: " .. tostring(warnings[#warnings]))
    assert(reads == 3 and legacy_reads == 2 and #writes == 3)
    assert(writes[1][1] == "B" and writes[1][2] == 200 and writes[1][3])
    assert(writes[2][1] == "A" and writes[2][2] == (is_dropbox and 409 or 412) and writes[2][3])
    assert(writes[3][1] == "A" and writes[3][2] == 200 and not writes[3][3])
    expect(remote_file, { apple = "A", banana = "B", shared = "Edited on the upgraded device" })
    expect(device_a, { apple = "A", banana = "B", shared = "Edited on the upgraded device" })
    expect(device_a .. ".sync", { apple = "A", banana = "B", shared = "Edited on the upgraded device" })
    expect(device_b, { banana = "B", shared = "Edited on the upgraded device" })
    assert(readFile(legacy_file) == legacy_bytes)
    if is_dropbox then
        local function cacheIdentity()
            return withDatabase(device_a .. ".sync", function(conn)
                return conn:rowexec("SELECT target FROM kindlehf_sync_target")
            end)
        end
        local identity, previous_access_token = cacheIdentity(), access_tokens.A
        withDatabase(device_a, function(conn)
            conn:exec("UPDATE vocabulary SET due_time = 75, note = 'A revised' WHERE word = 'apple'")
        end)
        assert(run(device_a, nil, target, remote_name), "Dropbox refresh lost the common ancestor")
        assert(oauth_requests == 3 and access_tokens.A ~= previous_access_token and cacheIdentity() == identity)
        assert(target.password == "fixture-refresh")
        expect(remote_file, { apple = "A revised", banana = "B", shared = "Edited on the upgraded device" })
        withDatabase(remote_file, function(conn)
            assert(tonumber(conn:rowexec("SELECT due_time FROM vocabulary WHERE word = 'apple'")) == 75)
        end)
    end
    -- Once a versioned target exists, an old cache must not treat a later
    -- addition made by an older device as a deletion in the new cloud file.
    seedLegacyCache(device_b, { late = "Added after the split" })
    withDatabase(device_b, function(conn)
        conn:exec([[INSERT INTO vocabulary (id, word, title_id, create_time, due_time, note)
            VALUES ('legacy:5:6C617465', 'late', 1, 5, 50, 'Added after the split')]])
    end)
    uploading_device = "B"
    assert(run(device_b, nil, target, remote_name))
    withDatabase(remote_file, function(conn)
        assert(conn:rowexec("SELECT note FROM vocabulary WHERE word = 'late'") == "Added after the split")
    end)
    -- Simulate removal of the new remote file and an unavailable legacy server.
    revision = 0
    legacy_status = 503
    assert(run(device_b, nil, target, remote_name) and legacy_reads == 2,
        "A confirmed versioned target imported the legacy file again")
end
