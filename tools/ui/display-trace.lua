-- Record final, merged UIManager submissions. SDL's software framebuffer paints
-- beyond the submitted region, so simulate a panel that only receives the requests.
local ffi = require("ffi")
local dbg = require("dbg")
local UI = require("ui/uimanager")
local Screen = require("device").screen
local time = require("ui/time")

ffi.cdef[[
int memcmp(const void *, const void *, size_t);
unsigned long crc32(unsigned long, const unsigned char *, unsigned int);
]]
local zlib = ffi.loadlib("z", 1)
local function digest(bb)
    local pixels = ffi.cast("const unsigned char *", bb.data)
    return string.format("%08x", tonumber(zlib.crc32(0, pixels, bb.stride * bb.h)))
end

-- Include every pixel outside the requested union, even a one-pixel edge.
local function residual(panel, bb)
    local stride = tonumber(bb.stride)
    local size = stride * tonumber(bb.h)
    if ffi.C.memcmp(panel.data, bb.data, size) == 0 then return 0 end
    local before = ffi.cast("const unsigned char *", panel.data)
    local after = ffi.cast("const unsigned char *", bb.data)
    local count = 0
    for line = 0, size - stride, stride do
        if ffi.C.memcmp(before + line, after + line, bb.stride) ~= 0 then
            for i = line, line + tonumber(bb.w) - 1 do
                if before[i] ~= after[i] then count = count + 1 end
            end
        end
    end
    return count
end

return function(output)
    local trace = assert(io.open(output .. "/display.tsv", "w"))
    -- KOAssistant can fork while this file is open. Do not copy buffered rows.
    trace:setvbuf("line")
    local verbose, paint = dbg.v, UI._repaint
    local start = time.now()
    local panel = Screen.bb:copy()
    local number, pending = 0, {}
    local function write(...)
        trace:write(table.concat({...}, "\t"), "\n")
    end

    local function commit()
        if #pending == 0 then return end
        local bb = Screen.bb
        assert(bb:getBytesPerPixel() == 1 and panel.stride == bb.stride and panel.h == bb.h)
        panel:setRotation(bb:getRotation())
        for _, r in ipairs(pending) do
            panel:blitFrom(bb, r.x, r.y, r.x, r.y, r.w, r.h)
        end
        write("frame", number, residual(panel, bb), digest(panel))
        pending = {}
    end

    local function submit(mode, r, dither)
        if #pending == 0 then number = number + 1 end
        pending[#pending + 1] = r
        write("update", number, time.to_ms(time.now() - start), Screen:getWidth(), Screen:getHeight(),
            mode, r.x, r.y, r.w, r.h, tostring(dither == true),
            tostring(G_reader_settings:isTrue("avoid_flashing_ui")))
    end

    function dbg:v(message, update, ...)
        if message == "triggering refresh" then
            submit(update.mode, update.region:copy(), update.dither)
        end
        return verbose(self, message, update, ...)
    end

    -- UIManager caches these functions at module load. Direct calls such as
    -- ReaderRolling's temporary bookmark marker bypass its queue entirely.
    local direct = {}
    local function observe(name, mode)
        local refresh = assert(Screen[name])
        direct[name] = { original = rawget(Screen, name) }
        Screen[name] = function(self, x, y, w, h, dither)
            submit(mode, { x = x, y = y, w = w, h = h }, dither)
            commit()
            return refresh(self, x, y, w, h, dither)
        end
    end
    observe("refreshFast", "fast")
    observe("refreshUI", "ui")
    observe("refreshFlashUI", "flashui")
    observe("refreshPartial", "partial")
    observe("refreshFull", "full")

    function UI:_repaint()
        paint(self)
        commit()
    end

    local function mark(label)
        write("probe", number, label, residual(panel, Screen.bb), digest(panel))
        trace:flush()
    end
    local function finish()
        UI._repaint, dbg.v = paint, verbose
        for name, entry in pairs(direct) do Screen[name] = entry.original end
        mark("end")
        panel:free()
        trace:close()
    end
    return mark, finish
end
