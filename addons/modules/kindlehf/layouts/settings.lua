-- One app-wide value keeps the five layouts and the shared Pin options in sync.
local key = "kindle_button_layouts"

local function read(settings)
    -- LuaSettings:readSetting(key, default) would write on first use.
    return settings:readSetting(key)
end

local function write(settings, value)
    return settings:saveSetting(key, value)
end

local function restore(settings, previous)
    if previous == nil and settings.delSetting then
        return settings:delSetting(key)
    end
    return write(settings, previous)
end

return function(model, currentSettings)
    local layouts = { defaults = model.defaults, catalog = model.catalog }

    local function load()
        local settings = currentSettings()
        return settings, read(settings)
    end

    -- Rendering can fall back to stock controls. Saving a draft must never
    -- replace another window's settings with that fallback.
    function layouts.readForEdit()
        local ok, _, value, problem = pcall(load)
        if not ok or problem then return nil, "Could not read button layout settings." end
        if value == nil then return model.defaults() end
        local snapshot = model.snapshot(value)
        if not snapshot then return nil, "Invalid button layout settings." end
        return snapshot
    end

    function layouts.get()
        return layouts.readForEdit() or model.defaults()
    end

    function layouts.custom(owner)
        return model.custom(layouts.get(), owner)
    end

    function layouts.apply(config)
        local snapshot = model.snapshot(config)
        if not snapshot then return nil, "Invalid button layout settings." end

        local readable, settings, previous, problem = pcall(load)
        if not readable or problem then
            return nil, "Could not read button layout settings."
        end

        -- LuaSettings keeps the supplied table by reference. Never expose a draft
        -- to it, and verify even a backend which silently ignores a write.
        local ok, result, failure = pcall(write, settings, snapshot)
        local checked, stored, issue = pcall(read, settings)
        if ok and result ~= false and not failure and checked and not issue then
            local applied = model.snapshot(stored)
            if applied and model.equal(config, applied) then return true end
        end

        if not checked or issue or not rawequal(stored, previous) then
            pcall(restore, settings, previous)
        end
        return nil, "Could not save button layout settings."
    end

    return layouts
end
