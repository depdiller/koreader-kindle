local JSON = require("json")

local context = ...
local basename = context.basename
local dropbox = context.dropbox
local exhausted = context.exhausted
local fixture = context.fixture
local http = context.http
local http_second = context.http_second
local readFile = context.readFile
local requestBody = context.requestBody
local response = context.response
local run = context.run
local server = context.server
local SyncService = context.SyncService
local unscoped = context.unscoped
local writeFile = context.writeFile

local unscoped_dropbox = { type = "dropbox", url = "/books", password = "fixture-token" }
local legacy_upload = false
http.request = function(request)
    local args = JSON.decode(request.headers["Dropbox-API-Arg"])
    assert(args.path == "/books/" .. basename(unscoped))
    if request.method == "GET" then
        return response(request, 200, { etag = '"legacy-tag"' }, readFile(http_second))
    end
    assert(request.method == "POST" and request.url:match("/files/upload$"))
    assert(args.mode == "overwrite" and args.autorename == false and args.strict_conflict == false)
    assert(request.headers["If-Match"] == '"legacy-tag"')
    legacy_upload = requestBody(request) == readFile(http_second)
    return response(request, 200)
end
SyncService.sync(unscoped_dropbox, unscoped, function(local_file, _, income_file)
    writeFile(local_file, readFile(income_file))
    return true
end, false)
assert(legacy_upload and readFile(unscoped .. ".sync") == readFile(http_second))

local function rejectsUnverified(target, code, headers, body)
    local path = fixture(target.type .. "-unverified", { word = "local" })
    writeFile(path .. ".sync", readFile(http_second))
    local before, cache_before = readFile(path), readFile(path .. ".sync")
    local requests, merged = 0, false
    http.request = function(request)
        requests = requests + 1
        assert(request.method == "GET", "unverified remote database was overwritten")
        return response(request, code, headers, body)
    end
    assert(not run(path, function()
        merged = true
        return true
    end, target))
    assert(not merged and requests == 1 and readFile(path) == before and readFile(path .. ".sync") == cache_before)
    assert(os.remove(path) and os.remove(path .. ".sync"))
end

for _, headers in ipairs({ {}, { etag = 'W/"weak"' }, { etag = "*" }, { etag = "unquoted" } }) do
    rejectsUnverified(server, 200, headers, readFile(http_second))
end
for _, metadata in ipairs({ "{}", '{"rev":"not-hexadecimal"}', "invalid JSON" }) do
    rejectsUnverified(dropbox, 200, { ["dropbox-api-result"] = metadata }, readFile(http_second))
end
rejectsUnverified(dropbox, 409, nil, '{"error":{".tag":"path","path":{".tag":"not_file"}}}')

local exhausted_before, exhausted_cache = readFile(exhausted), readFile(exhausted .. ".sync")
local reads, writes = 0, 0
http.request = function(request)
    if request.method == "GET" then
        reads = reads + 1
        assert(reads <= 3, "too many retry attempts")
        return response(request, 200, { etag = '"another-version"' }, readFile(http_second))
    end
    writes = writes + 1
    assert(request.headers["If-Match"] == '"another-version"')
    requestBody(request)
    return response(request, 412)
end
assert(not run(exhausted) and reads == 3 and writes == 3)
assert(readFile(exhausted) == exhausted_before and readFile(exhausted .. ".sync") == exhausted_cache)
