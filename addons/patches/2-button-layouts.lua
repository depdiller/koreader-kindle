local DataStorage = require("datastorage")
local modules = DataStorage:getDataDir() .. "/patches/kindlehf/layouts/"
local model = dofile(modules .. "model.lua")
local settings = dofile(modules .. "settings.lua")

package.loaded.kindle_button_layouts = settings(model, function()
    return G_reader_settings
end)
