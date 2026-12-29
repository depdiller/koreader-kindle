local DataStorage = require("datastorage")
local Dictionary = require("apps/reader/modules/readerdictionary")
local QuickLookup = require("ui/widget/dictquicklookup")

-- Patches 21 and 22 own the actual result dialogs. Install after them,
-- without changing the constructors or the button callbacks they capture.
if package.loaded.kindle_pin then return end
local root = DataStorage:getDataDir() .. "/patches/kindlehf/pinned/"
local modules = {}
local function module(name)
    if not modules[name] then
        local chunk = assert(loadfile(root .. name .. ".lua"))
        modules[name] = chunk(module)
    end
    return modules[name]
end

local Pin = module("session")(module("lifecycle"))
module("requests").install(Pin, Dictionary, QuickLookup)
package.loaded.kindle_pin = Pin

local layouts = package.loaded.kindle_button_layouts
if layouts and layouts.apply then
    local apply = layouts.apply
    function layouts.apply(config)
        local ok, reason = apply(config)
        if ok then Pin.settingsChanged() end
        return ok, reason
    end
end
