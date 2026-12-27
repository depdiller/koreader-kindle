-- Bind transitions to the instance, never to the plugin class. The session
-- consumes a clock, reads, writes and view callbacks, with no KOReader imports.
return function(vbw, ports)
    vbw._review = ports.Review.new()
    vbw._view_mode = "list"

    function vbw:_populateItems()
        self:_clearContent(self._view_mode)
        if self._view_mode == "list" then
            local ok, err = pcall(self._populateListView, self)
            if not ok then
                ports.warn("Vocab Words: unable to render", err)
                self:_showListStatus("error")
            end
        elseif self._review.status == "error" then
            self:_reviewLoadFailed("queue")
        elseif self._review.status == "done" or self._review.status == "empty" then
            self:_showReviewComplete()
        else
            self:_renderCurrentCard()
        end
    end

    function vbw:_startReview()
        local err = self._review:start(ports.now(), ports.getDueCardIds)
        self._view_mode = "card"
        if err then ports.warn("Vocab Review: unable to load queue", err) end
        self:_populateItems()
    end

    function vbw:_backToWords()
        self._view_mode = "list"
        self._list_items = nil
        self._review:clear()
        self:_clearReviewWidgets()
        self:_populateItems()
    end

    function vbw:reloadItems()
        self._list_items = nil
        if self._view_mode ~= "list" then
            self:_startReview()
        else
            self:_populateItems()
        end
    end

    function vbw:vocabularyCardChanged(id)
        if self._view_mode == "list" then
            self:reloadItems()
        elseif self._review.item and self._review.item.id == id then
            self._review:invalidate()
            self:_renderCurrentCard()
        end
    end

    function vbw:_resetProgress()
        if ports.resetProgress() then self:reloadItems() end
    end

    function vbw:_renderCurrentCard(quote_line)
        local item, err = self._review:current(ports.getReviewCard)
        if item == nil then
            ports.warn("Vocab Review: unable to read the current card", err)
            self:_reviewLoadFailed("card")
        elseif not item then
            self:_showReviewComplete()
        else
            self:_showReviewCard(item, quote_line)
        end
    end

    function vbw:_revealAnswer(item, quote_line)
        if self._review:reveal(item) then self:_renderCurrentCard(quote_line) end
    end

    function vbw:_reviewAnswer(is_got, item)
        if not ports.shown(self) then return end
        local saved = self._review:grade(item, is_got, ports.saveReview)
        if saved == nil then return end
        self:_renderCurrentCard()
        if not saved and self._review.item and self._review.item.id == item.id then
            self:_reviewChanged()
        end
    end

    function vbw:_showReviewComplete()
        local counts, err = ports.summary()
        if not counts then
            ports.warn("Vocab Review: unable to read schedule", err)
            self:_reviewLoadFailed("schedule")
            return
        end
        self:_renderSchedule(counts)
    end
end
