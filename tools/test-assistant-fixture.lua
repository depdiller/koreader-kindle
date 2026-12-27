-- Host scenarios run the plugin in an isolated Lua environment. Resolve every
-- internal import from the selected tree, even when testing an extracted ZIP.
local tools = arg[0]:match("^(.*[/])") or "./"
local host = { dispatcher = true, luasettings = true, datastorage = true, util = true, optmath = true }

return function(modules, configuration, packaged)
    if not packaged and arg[1] then
        assert(arg[1] == "--packaged" and arg[2], "Expected --packaged KOREADER_DIRECTORY")
        packaged = arg[2]
    end
    local root = (packaged or tools .. "../addons") .. "/plugins/koassistant.koplugin/"
    local env = setmetatable({ package = { loaded = modules } }, { __index = _G })
    env._G = env
    local loading = {}

    -- KOReader executes main.lua directly, before constructing the instance.
    function env.loadMain()
        return setfenv(assert(loadfile(root .. "main.lua")), env)()
    end

    function env.dofile(path)
        assert(path == root .. "configuration.lua", "Unexpected configuration path: " .. path)
        env.configuration_loaded = true
        return configuration
    end

    function env.require(name)
        if modules[name] then return modules[name] end
        if host[name] or name:match("^ui/") or name:match("^apps/") or name:match("^ffi/") or name:match("^libs/") then
            -- KOReader widgets and services unused by the current scenario.
            modules[name] = {}
            return modules[name]
        end
        assert(not loading[name], "Circular plugin dependency: " .. name)
        local file = root .. name:gsub("%.", "/") .. ".lua"
        local chunk = setfenv(assert(loadfile(file)), env)
        loading[name] = true
        local value = chunk(name)
        loading[name] = nil
        if value ~= nil then modules[name] = value end
        if modules[name] == nil then modules[name] = true end
        return modules[name]
    end
    return env
end
