-- An empty proxy traps even assignments to names that are already allowed.
local function readonly(name, allowed)
    return setmetatable({}, {
        __index = function(_, key)
            if allowed[key] ~= nil then return allowed[key] end
            error("Forbidden read of " .. name .. "." .. tostring(key), 2)
        end,
        __newindex = function(_, key)
            error("Forbidden write to " .. name .. "." .. tostring(key), 2)
        end,
        __metatable = false,
    })
end

local function environment(name)
    local list = { sort = table.sort }
    local allowed = {
        assert = assert, type = type, setmetatable = setmetatable,
        ipairs = ipairs, pairs = pairs, unpack = unpack,
        math = readonly("math", {
            abs = math.abs, ceil = math.ceil, floor = math.floor, max = math.max, min = math.min,
        }),
        table = readonly("table", list),
    }
    if name == "platform/locale" then allowed.next = next end
    if name == "notes/editor" or name == "selection/annotations" then
        allowed.pcall, allowed.error = pcall, error
    end
    if name == "koassistant_action_slots" then allowed.tonumber, allowed.error = tonumber, error end
    if name == "koassistant_stream_response" then allowed.tostring = tostring end
    if name == "lookup/translation-format" or name == "vocabulary/storage/reconciliation" then
        list.concat = table.concat
    end
    if name == "koassistant_compose" then
        list.concat = table.concat
        allowed.string = readonly("string", { format = string.format })
    end
    return readonly(name, allowed)
end

-- Inspect nested functions too. An import inside a rarely triggered error path
-- must fail even if the example only exercises the success path.
local jitutil = require("jit.util")
local opcodes = require("jit.vmdef").bcnames
local function checkGlobals(chunk, env)
    local info = jitutil.funcinfo(chunk)
    for pc = 1, info.bytecodes - 1 do
        local instruction = jitutil.funcbc(chunk, pc)
        local offset = (instruction % 256) * 6
        local op = opcodes:sub(offset + 1, offset + 4)
        if op == "GGET" or op == "GSET" then
            local key = jitutil.funck(chunk, -1 - bit.rshift(instruction, 16))
            assert(op ~= "GSET", info.source .. " writes global " .. key)
            assert(env[key])
        end
    end
    for i = 1, info.gcconsts do
        local child = jitutil.funck(chunk, -i)
        if type(child) == "proto" then checkGlobals(child, env) end
    end
end

local function loadCore(name)
    local dir = name:match("^koassistant_") and "addons/plugins/koassistant.koplugin/" or "addons/modules/kindlehf/"
    local chunk = assert(loadfile(dir .. name .. ".lua"))
    local env = environment(name)
    checkGlobals(chunk, env)
    return setfenv(chunk, env)(), env
end

return loadCore
