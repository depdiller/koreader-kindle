-- Run in a fresh LuaJIT process in an extracted Kindle ZIP. Keep the actual
-- MTK adapter, FFI structs, clipping and rotation. No device file is opened.
local ffi = require("ffi")
local C = ffi.C
local function yes() return true end
local function no() return false end
local function noop() end
local function capture(fd, command, data)
    assert(fd == -1)
    if command == C.MXCFB_SEND_UPDATE_MTK then
        local r = data.update_region
        print("send", data.update_marker, data.waveform_mode, data.update_mode,
              r.left, r.top, r.width, r.height, data.flags)
    elseif command == C.MXCFB_WAIT_FOR_UPDATE_SUBMISSION then
        print("submit", data[0])
    else
        assert(command == C.MXCFB_WAIT_FOR_UPDATE_COMPLETE)
        print("complete", data.update_marker)
    end
    return 0
end
package.loaded.ffi = setmetatable({ C = setmetatable({ ioctl = capture }, { __index = C }) }, { __index = ffi })
package.loaded["libs/libkoreader-lfs"] = {}
package.loaded["ffi/util"] = {}
package.loaded["ffi/posix_h"] = {}
package.loaded["ffi/framebuffer_linux"] = {
    init = noop,
    extend = function(self, obj) obj.parent = self return obj end,
}

local fb = require("ffi/framebuffer_mxcfb")
local axis = 0
local bb = { w = 1272, h = 1696 }
function bb:getRotation() return axis end
function bb:getWidth() return axis == 0 and bb.w or bb.h end
function bb:getHeight() return axis == 0 and bb.h or bb.w end

local file = assert(io.open("ffi/blitbuffer.lua"))
local source = file:read("*a")
file:close()
for _, method in ipairs({"getPhysicalRect", "getBoundedRect"}) do
    local start = assert(source:find("function BB_mt.__index:" .. method .. "(", 1, true))
    local stop = assert(source:find("\nend", start, true)) + 3
    local env = { BB_mt = { __index = bb }, floor = math.floor, ceil = math.ceil }
    setfenv(assert(loadstring(source:sub(start, stop), method)), env)()
end

fb.device = { isKindle = yes, isMTK = yes, isREAGL = yes, isRex = no, isZelda = no }
fb.fd, fb.bb, fb.debug = -1, bb, noop
fb.getWidth, fb.getHeight, fb.getRotationMode = bb.getWidth, bb.getHeight, bb.getRotation
fb:init()
if arg[2] then
    axis = assert(tonumber(arg[2]))
    local methods = { partial = "refreshPartialImp", flashui = "refreshFlashUIImp", ui = "refreshUIImp" }
    for line in io.lines(arg[1]) do
        if not line:match("^swipe\t") then
            local mode, x, y, w, h = line:match("^%d+\t(%w+)\t(%d+)\t(%d+)\t(%d+)\t(%d+)$")
            fb[assert(methods[mode])](fb, tonumber(x), tonumber(y), tonumber(w), tonumber(h))
        end
    end
    return
end
for line in io.lines(arg[1]) do
    local mode = line:match("^refresh\t.-\t.-\t(%w+)$")
    if mode and mode ~= "nil" then
        fb["refresh" .. mode .. "Imp"](fb, 0, 0, bb:getWidth(), bb:getHeight())
    end
end
for rotation = 0, 1 do
    axis = rotation
    fb:refreshUIImp(-8, 24, 112, 80)
    fb:refreshFastImp(1, 20, 1, 90)
    fb:refreshPartialImp(300, 41, 98, 121)
    fb:refreshFullImp(0, 0, bb:getWidth(), bb:getHeight())
end
