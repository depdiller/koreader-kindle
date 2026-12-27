local Review = {}
Review.__index = Review

function Review.new()
    return setmetatable({ index = 0, revealed = false, stats = { total = 0, correct = 0 } }, Review)
end

function Review:start(cutoff, getDueCardIds)
    local queue, problem = getDueCardIds(cutoff)
    self.cutoff = cutoff
    self.index = 1
    self.revealed = false
    self.queue = queue
    self.item = nil
    self.stats = { total = 0, correct = 0 }
    self.status = not queue and "error" or (#queue == 0 and "empty" or nil)
    return problem
end

function Review:invalidate()
    self.item = nil
    self.revealed = false
end

function Review:clear()
    self:invalidate()
    self.queue = nil
    self.status = nil
end

function Review:current(getReviewCard)
    if self.item then return self.item end
    while self.queue and self.queue[self.index] do
        local item, problem = getReviewCard(self.queue[self.index], self.cutoff)
        if item == nil then return nil, problem end
        if item then
            self.item = item
            return item
        end
        -- A card removed, hidden, or postponed since this session began is no longer eligible.
        self:advance()
    end
    self.queue = nil
    self.status = "done"
    return false
end

function Review:advance()
    self.index = self.index + 1
    self:invalidate()
end

function Review:reveal(item)
    if not item or self.item ~= item or self.revealed then return false end
    self.revealed = true
    return true
end

-- A stale callback and a failed write both leave the current frame in place.
-- Only a rejected snapshot requires reading the same queue position again.
function Review:grade(item, remembered, save)
    if not self.revealed or not item or self.item ~= item or not item.note or item.note == "" then return end
    local saved, problem = save(item, remembered)
    if saved == nil then return nil, problem end
    if not saved then
        self:invalidate()
        return false
    end
    self.stats.total = self.stats.total + 1
    if remembered then self.stats.correct = self.stats.correct + 1 end
    self:advance()
    return true
end

return Review
