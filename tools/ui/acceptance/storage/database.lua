local SQ3 = require("lua-ljsqlite3/init")

local db_path = ...

local function progress()
    local conn = SQ3.open(db_path)
    local counts = conn:rowexec("SELECT review_count || '/' || streak_count FROM vocabulary WHERE word='harbour'")
    conn:close()
    return counts
end

local function cacheHeader()
    local file = io.open(db_path .. ".sync", "rb")
    if not file then return nil end
    local bytes = file:read(15)
    file:close()
    return bytes
end

return {
    progress = progress,
    cacheHeader = cacheHeader,
}
