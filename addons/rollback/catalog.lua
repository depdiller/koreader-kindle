-- Narrow GitHub's release list to complete stable packages from our current series.
-- Only names and checksums cross the boundary. URLs are built by the updater.
local dir, current = ...
current = assert(tonumber(current))
local function digest(value)
    return type(value) == "string" and #value == 64 and value:match("^[0-9a-f]+$")
end

local function published(row)
    if type(row) ~= "table" or row.draft ~= false or row.prerelease ~= false
            or type(row.assets) ~= "table" or type(row.tag_name) ~= "string" then return end
    local id = row.tag_name:match("^kindlehf%-2025%.10%-([1-9]%d*)$")
    if not id or #id > 8 then return end
    local name = "koreader-kindlehf-v2025.10-" .. id .. ".zip"
    local zip, sums
    for _, asset in ipairs(row.assets) do
        if type(asset) == "table" and asset.state == "uploaded" then
            if asset.name == name and type(asset.digest) == "string" then
                if zip then return end
                zip = digest(asset.digest:match("^sha256:(.*)$"))
            elseif asset.name == "SHA256SUMS" then
                sums = true
            end
        end
    end
    if zip and sums then return tonumber(id), zip end
end

-- Dates are display metadata only. Never copy release titles or links into the picker.
local months = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"}
local function display_date(value)
    if type(value) ~= "string" then return end
    local year, month, day = value:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T%d%d:%d%d:%d%dZ$")
    month, day = months[tonumber(month)], tonumber(day)
    if month and day and day >= 1 and day <= 31 then return day .. " " .. month .. " " .. year end
end

local function fetch()
    local input = io.open(dir .. "/releases.json", "rb")
    if not input then return end
    local data = input:read("*a")
    input:close()
    local json = dofile("common/dkjson.lua")
    local rows, pos, err = json.decode(data)
    if err or type(rows) ~= "table" or not rows[1] or data:sub(pos):find("%S") then return end
    local hashes, dates = {}, {}
    for _, row in ipairs(rows) do
        local n, hash = published(row)
        if n then
            dates[n] = display_date(row.published_at)
            if hashes[n] ~= nil then hashes[n] = false else hashes[n] = hash end
        end
    end
    return hashes, dates
end

local remote, dates = fetch()
local candidates = {}
for line in io.lines(dir .. "/index") do
    local id, origin = line:match("^(%d+) %x+ %x+ (%x+)$")
    local n = tonumber(id)
    if n and n < current and (not remote or remote[n] == origin) then
        candidates[#candidates+1] = n
    end
end
local pins = assert(io.open(dir .. "/published", "w"))
for n, hash in pairs(remote or {}) do
    if hash and n > 40 and n <= current then
        assert(pins:write(n, " ", hash, "\n"))
        if n < current then candidates[#candidates+1] = n end
    end
end
assert(pins:close())
table.sort(candidates, function(a, b) return a > b end)
local output = assert(io.open(dir .. "/choices", "w"))
assert(output:write(current, "\n"))
local labels = assert(io.open(dir .. "/choices.dates", "w"))
for _, number in ipairs(candidates) do
    assert(output:write(number, "\n"))
    if dates and dates[number] then assert(labels:write(number, " ", dates[number], "\n")) end
end
assert(labels:close())
assert(output:close())
