-- Compiled callbacks must not look like live owners. A real key must keep the graph reachable.
local collect = dofile("tools/ui/window-stack/retention.lua")

local function warm(watched, owners)
    local reader = { document = {}, plugin = {} }
    local details = { onSelect = function() return reader end }
    watched.reader, watched.plugin, watched.document = reader, reader.plugin, reader.document
    watched.details = details
    if owners then owners[details] = true end
    local function callback() return details.onSelect end
    local callbacks = {}
    for i = 1, 1000 do callbacks[i] = callback end
    local count = 0
    for i = 1, 1000 do
        if callbacks[i]() then count = count + 1 end
    end
    assert(count == 1000)
end

local watched = setmetatable({}, { __mode = "v" })
warm(watched)
collect()
assert(not next(watched), "Compiled callback falsely retained its old window")

local owners = {}
warm(watched, owners)
collect()
assert(watched.reader and watched.plugin and watched.document and watched.details)
assert(owners[watched.details], "The test ignored a strong window key")
owners = nil
collect()
assert(not next(watched), "Dropping the last owner should release its graph")
print("Window retention distinguishes compiled callbacks from strong owners")
