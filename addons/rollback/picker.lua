-- KUAL starts us from the installed KOReader directory with a fresh KO_HOME.
-- Keep reader.lua (including migrations, user patches and plugins) out of this process.
local choices, output = assert(arg[1]), assert(arg[2])
local home = os.getenv("KO_HOME")
assert(home and home:match("^/") and home ~= "/mnt/us/koreader", "missing isolated KO_HOME")
local bin = assert(arg[0]:match("^(.+)/[^/]+$"))
local current, targets = nil, {}
for number in io.lines(choices) do
    assert(number:match("^[1-9]%d*$") and #number <= 8, "invalid release")
    if current then
        assert(tonumber(number) < tonumber(targets[#targets] or current), "invalid release order")
        targets[#targets + 1] = number
    else
        current = number
    end
end
assert(current, "missing current release")

local dates = {}
local labels = io.open(choices .. ".dates", "r")
if labels then
    for line in labels:lines() do
        local id, date = line:match("^(%d+) (%d%d? %a%a%a %d%d%d%d)$")
        if id then dates[id] = date end
    end
    labels:close()
end

require("setupkoenv")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):wrap({ language = "en", flash_ui = false, avoid_flashing_ui = true })
require("gettext").changeLang("en")
local bb = require("ffi/blitbuffer")
bb:setUseCBB(true)
bb:enableCBB(true)

local Device = require("device")
local ok, selected = xpcall(function()
    require("document/canvascontext"):init(Device)
    require("ui/bidi").setup("en")
    local choose = dofile(bin .. "/dialog-v4.lua")
    return choose(current, targets, dates)
end, debug.traceback)
Device:exit()
assert(ok, selected)

-- Publish only after the UI loop and device shutdown both succeeded.
if selected then
    local pending = output .. ".tmp"
    local file = assert(io.open(pending, "w"))
    assert(file:write(selected, "\n"))
    assert(file:close())
    assert(os.rename(pending, output))
end
os.exit(0, true)
