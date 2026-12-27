local UI = require("ui/uimanager")
local Device = require("device")
local screen = Device.screen
local Event = require("ui/event")
local Geom = require("ui/geometry")
local BD = require("ui/bidi")
local time = require("ui/time")
local Network = require("ui/network/manager")
local BB = require("ffi/blitbuffer")
local Size = require("ui/size")

local function top()
    UI:forceRePaint()
    return UI:getTopmostVisibleWidget()
end

local function gesture(name, x, y)
    UI:sendEvent(Event:new("Gesture", { ges = name, pos = Geom:new{x=x,y=y}, time=time.now() }))
    UI:forceRePaint()
end

local function press(box, offset, hold)
    local x, y = box.x + (offset or math.floor(box.w/2)), box.y + math.floor(box.h/2)
    if hold then
        gesture("hold", x, y)
        gesture("hold_release", x, y)
    else
        gesture("tap", x, y)
    end
end

local function ink(box)
    assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
        and box.y + box.h <= screen:getHeight(), "Offscreen control")
    local count = 0
    for y = box.y, box.y + box.h - 1 do
        for x = box.x, box.x + box.w - 1 do
            if screen.bb:getPixel(x,y):getColor8().a < 240 then count = count + 1 end
        end
    end
    return count
end

local function divider(x, y, w, h)
    for py = y, y + h - 1 do
        for px = x, x + w - 1 do
            assert(screen.bb:getPixel(px, py):getColor8().a == BB.COLOR_GRAY.a,
                "Broken dock separator at " .. px .. "," .. py)
        end
    end
end

local function toolbar(bar)
    local box = bar.dimen
    local sep, pad = Size.line.medium, Size.span.vertical_default
    local target = math.ceil(9.6 * (Device:getDeviceScreenDPI() or screen:getDPI()) / 25.4)
    assert(bar.zero_sep and bar.sep_width == sep and box.w == bar.width and #bar.buttons > 0)
    assert(box.x >= 0 and box.y >= 0 and box.x + box.w <= screen:getWidth()
        and box.y + box.h <= screen:getHeight(), "Offscreen dock")
    local y = box.y
    local measurements = {}
    -- TextViewer may prepend a titlebar focus target to buttons_layout on D-pad devices.
    for _, row in ipairs(bar.buttons) do
        assert(#row > 0, "Empty dock row")
        divider(box.x, y, box.w, sep)
        y = y + sep + pad
        -- A solitary icon retains its square target when wrapped labels occupy separate rows.
        local first = assert(bar:getButtonById(row[1].id)).dimen
        local width = #row == 1 and row[1].icon and target or box.w
        local left = box.x + math.floor((box.w - width) / 2)
        local x, height = left, first.h
        for j = 1, #row do
            local column = BD.mirroredUILayout() and #row + 1 - j or j
            local id = assert(row[column].id)
            local cell = assert(bar:getButtonById(id), id)
            local b = cell.dimen
            assert(cell.ges_events.TapSelectButton[1].range == b, "Wrong tap range: " .. id)
            assert(b.x == x and b.y == y and b.h == height,
                string.format("%s at %d,%d, expected %d,%d", id, b.x, b.y, x, y))
            assert(b.w >= target and b.h >= target, "Small dock button: " .. id .. " " .. b.w .. "x" .. b.h)
            local n = ink{x=b.x+3, y=b.y+3, w=b.w-6, h=b.h-6}
            assert(n > 0, "Blank command: " .. id)
            measurements[#measurements+1] = string.format("%s=%d,%d,%d,%d,%d", id, b.x, b.y, b.w, b.h, n)
            x = x + b.w
            if j < #row then
                divider(x, y, sep, height)
                x = x + sep
            end
        end
        assert(x == left + width, "Unexpected dock row width")
        y = y + height + pad
    end
    assert(y == box.y + box.h, "Unexpected dock height")
    return table.concat(measurements, "|")
end

local function button(view, id)
    return assert(view.button_table:getButtonById(id), id)
end

local function tapCorner(box, right, bottom)
    gesture("tap", box.x + (right and box.w - 1 or 0), box.y + (bottom and box.h - 1 or 0))
end

local function await(predicate, reason)
    local deadline = time.now() + time.s(8)
    while not predicate() do
        assert(time.now() < deadline, reason)
        coroutine.yield()
    end
end

local directory = assert(os.getenv("KINDLE_ACCEPT_DIR")) .. "/lookup/"
local controls = {
    top = top,
    gesture = gesture,
    press = press,
    ink = ink,
    toolbar = toolbar,
    button = button,
    tapCorner = tapCorner,
    await = await,
}
local dictionaries = dofile(directory .. "dictionary.lua")(controls)
local wikipedia = dofile(directory .. "wikipedia.lua")(controls)
local article, retryArticle = dofile(directory .. "replace-card.lua")(controls)
local translations = dofile(directory .. "translation.lua")(controls, article, retryArticle)

return function(reader, point, probe, finish)
    local restore = {}
    local function replace(object,key,value)
        local old=rawget(object,key)
        restore[#restore+1]=function() object[key]=old end
        object[key]=value
    end
    local thread=coroutine.create(function()
        replace(Network,"willRerunWhenOnline",function() return false end)
        dictionaries(reader,probe,replace)
        wikipedia(reader,probe,replace)
        translations(reader,point,probe,replace)
    end)
    local function step()
        local ok,err=coroutine.resume(thread)
        if ok and coroutine.status(thread)~="dead" then
            UI:scheduleIn(0.05,step)
            return
        end
        for i=#restore,1,-1 do restore[i]() end
        if not ok then finish(false,debug.traceback(thread,err)) else finish(true) end
    end
    step()
end
