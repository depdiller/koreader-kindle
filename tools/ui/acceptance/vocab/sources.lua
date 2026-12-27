local Event = require("ui/event")
local UIManager = require("ui/uimanager")

local controls, passage, review, screen = ...
local await = controls.await
local identical = controls.identical
local override = controls.override
local reviewAction = controls.reviewAction
local state = controls.state
local tap = controls.tap
local top = controls.top
local startReview = review.startReview

return function(reader, probe)
    local thumbnail = reader.thumbnail
    local pointer = reader.document:getXPointer()
    thumbnail:onShowPageBrowser()
    local browser = top()
    assert(browser.ui == reader and browser.grid)
    local count
    await(function()
        count = 0
        for _, frame in ipairs(browser.grid) do
            if frame[1] and frame[1][1] and frame[1][1].is_page_thumbnail then count = count + 1 end
        end
        return count > 0 and not thumbnail.req_in_progress and not thumbnail._standby_prevented
    end, "PageBrowser")
    probe(passage, "page-browser", tostring(count))
    local id = browser.requests_batch_id
    browser:onClose()
    assert(not thumbnail.thumbnails_requests[id] and reader.document:getXPointer() == pointer)
    local words = startReview(reader)
    tap(reviewAction(words, "Show answer"))
    local original = state(words)
    local view, callbacks = nil, {}
    local function pending()
        return view.requests and view.requests.pending or view.page_request
    end
    local function holdWorker()
        local batch = assert(pending())
        local req = thumbnail.thumbnails_requests[batch][1]
        assert(req.vocab_preview and req.source_range)
        local done = req.when_generated_callback
        callbacks[#callbacks + 1] = function(tile) done(tile, batch, true) end
    end
    local function open()
        tap(reviewAction(words, "View in book"))
        view = assert(words._book_passage)
        assert(view == top())
    end
    local obsolete = setmetatable({}, {__index = function() error("Obsolete tile accessed") end})
    override(thumbnail, "_ensureTileGeneration_action", function() end, function()
        open()
        holdWorker()
        probe(passage, "review-loading", view.status.text)
        view:loadPage(view.page)
        holdWorker()
        callbacks[2](nil)
        callbacks[1](obsolete)
        assert(not view.image and not pending() and view.status.text == "Unable to display page. Tap to retry.")
        probe(passage, "review-late-error", view.status.text)
        view:onTap()
        holdWorker()
        view.source_matches = function() return false end
        callbacks[3](obsolete)
        assert(not view.image and not pending() and view.status.text == "This passage is no longer available.")
        probe(passage, "review-lost", view.status.text)
        tap(view.close_button)
        assert(top() == words and identical(original, state(words)))
    end)
    words:onClose()
    words = startReview(reader)
    tap(reviewAction(words, "Show answer"))
    override(thumbnail, "_ensureTileGeneration_action", function() end, function()
        open()
        holdWorker()
    end)
    local mode = screen:getRotationMode()
    UIManager:broadcastEvent(Event:new("SetRotationMode", (mode + 1) % 4))
    await(function() return not UIManager:isWidgetShown(view) end, "Passage rotation")
    assert(not words._book_passage and not pending() and screen:getRotationMode() ~= mode)
    local dirty = UIManager.setDirty
    override(UIManager, "setDirty", function(manager, widget, ...)
        assert(widget ~= view and widget ~= words, "Late tile invalidated Review")
        return dirty(manager, widget, ...)
    end, function() callbacks[4](obsolete) end)
    assert(not view.image and not pending())
    if UIManager:isWidgetShown(words) then
        assert(identical(original, state(words)))
        words:onClose()
    end
    assert(top() == reader)
    probe(passage, "rotated-after-late-tile", tostring(screen:getRotationMode()))
    UIManager:broadcastEvent(Event:new("SetRotationMode", mode))
    await(function() return screen:getRotationMode() == mode end, "Restore orientation")
    words = startReview(reader)
    tap(reviewAction(words, "Show answer"))
    open()
    await(function() return view.image and not pending() end, "Review source")
    assert(view.source_range and view.page_label.text == "Page " .. view.page)
    probe(passage, "review-source", view.page_label.text)
    tap(view.close_button)
    assert(top() == words and identical(original, state(words)) and not words._book_passage)
    probe(passage, "review-return", state(words).word)
    words:onClose()
end
