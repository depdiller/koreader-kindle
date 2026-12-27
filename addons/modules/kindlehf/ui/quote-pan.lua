-- Text lines and HTML pages use different offset units. Only the two
-- supplied operations interpret the offset. Gesture distances are pixels.
local Pan = {}
Pan.__index = Pan

local diagonal = { northeast = true, northwest = true, southeast = true, southwest = true }

local function vertical(direction)
    return direction == "north" or direction == "south"
end

function Pan.new(interval, getOffset, scrollFrom)
    return setmetatable({ interval = interval, getOffset = getOffset, scrollFrom = scrollFrom }, Pan)
end

function Pan:reset()
    self.start, self.offset, self.last_update = nil, nil, nil
end

function Pan:move(gesture)
    if not self.start and vertical(gesture.direction) then
        self.start, self.offset = gesture.start_pos, self.getOffset()
    end
    if self.start and (not self.last_update or gesture.time - self.last_update >= self.interval) then
        local dy = gesture.pos.y - gesture.start_pos.y
        if self.scrollFrom(self.offset, dy) then self.last_update = gesture.time end
    end
    return true
end

local function finish(self, gesture, onText, screenshotDistance)
    local first, origin = self.start, self.offset
    self:reset()
    local swipe = gesture.ges == "swipe" and onText(gesture.pos)
    local angled = swipe and diagonal[gesture.direction]
    if angled and gesture.distance and gesture.distance >= screenshotDistance() then
        -- A curved screenshot gesture can begin as a vertical pan. Restore
        -- the initial position before the native handler reads the framebuffer.
        return false, first and self.scrollFrom(origin, 0)
    end
    if first then
        local last = gesture.end_pos or gesture.pos
        self.scrollFrom(origin, last.y - first.y)
        return true
    end
    if swipe and gesture.end_pos and vertical(gesture.direction) then
        self.scrollFrom(self.getOffset(), gesture.end_pos.y - gesture.pos.y)
        return true
    end
    return angled == true
end

-- Returns whether to consume the event and whether to repaint before delegation.
function Pan:handle(gesture, onText, screenshotDistance)
    local kind = gesture.ges
    if kind == "pan" and gesture.start_pos and onText(gesture.start_pos) then
        return self:move(gesture)
    elseif kind == "swipe" or kind == "pan_release" or kind == "multiswipe" then
        return finish(self, gesture, onText, screenshotDistance)
    elseif kind == "touch" then
        self:reset()
    end
    return false
end

return Pan
