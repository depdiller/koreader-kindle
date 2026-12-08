local Review = {}
Review.__index = Review

function Review.new()
    return setmetatable({ index = 0, revealed = false, stats = { total = 0, correct = 0 } }, Review)
end

function Review:start(cutoff, getDueWords)
    local queue, problem = getDueWords(cutoff)
    self.cutoff = cutoff
    self.index = 1
    self.revealed = false
    self.queue = queue
    self.item = nil
    self.stats = { total = 0, correct = 0 }
    self.status = not queue and "error" or (#queue == 0 and "empty" or nil)
    return problem
end

function Review:clear()
    self.queue = nil
    self.item = nil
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
    self.revealed = false
    self.item = nil
end

function Review:canGrade(item)
    return self.revealed and item and self.item == item and item.note and item.note ~= ""
end

function Review:recordGrade(remembered)
    self.stats.total = self.stats.total + 1
    if remembered then self.stats.correct = self.stats.correct + 1 end
end

return Review
