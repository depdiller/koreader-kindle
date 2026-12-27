-- Compile the exact NUL-delimited input list without executing any module.
-- One process keeps installation checks cheap as the number of sources grows.
local count = 0
for path in io.read("*a"):gmatch("[^%z]+") do
    local chunk = assert(loadfile(path))
    assert(#string.dump(chunk, true) > 0, "Empty bytecode for " .. path)
    count = count + 1
end
assert(count > 0, "No Lua inputs")
print("LuaJIT verified " .. count .. " sources")
