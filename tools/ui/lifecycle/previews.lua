local Device = require("device")
local Event = require("ui/event")
local time = require("ui/time")
local UIManager = require("ui/uimanager")

local fixture = ...
local checkClosed = fixture.checkClosed
local click = fixture.click
local complete = fixture.complete
local measure = fixture.measure
local openBookNote = fixture.openBookNote
local pendingPageRequest = fixture.pendingPageRequest
local reader = fixture.reader
local top = fixture.top

local function checkPageBrowser(nextStep)
    local thumbnail = reader.thumbnail
    local pointer = reader.document:getXPointer()
    local _, _, open_fds = measure()
    thumbnail:onShowPageBrowser()
    local browser = top()
    assert(browser.ui == reader and browser.grid, "Reader did not open the stock PageBrowser")
    local deadline = time.now() + time.s(12)
    local function awaitCleanup()
        local ok, err = xpcall(function()
            if thumbnail.req_in_progress or thumbnail._standby_prevented then
                assert(time.now() < deadline, "PageBrowser processing did not finish")
                UIManager:scheduleIn(0.05, awaitCleanup)
            else
                local _, _, remaining_fds = measure()
                assert(remaining_fds == open_fds, "PageBrowser left a thumbnail descriptor open")
                print("Stock PageBrowser rendered a tile, preserved reading position and released its requests")
                nextStep()
            end
        end, debug.traceback)
        if not ok then complete(ok, err) end
    end
    local function awaitTile()
        local ok, err = xpcall(function()
            for _, frame in ipairs(browser.grid) do
                local tile = frame[1][1]
                if tile and tile.is_page_thumbnail then
                    local batch = browser.requests_batch_id
                    browser:onClose()
                    assert(top() == reader and reader.document:getXPointer() == pointer)
                    assert(not thumbnail.thumbnails_requests[batch], "PageBrowser left queued requests")
                    local pending = thumbnail.req_in_progress
                    if pending and pending.batch_id == batch then
                        assert(not pending.when_generated_callback, "PageBrowser retained its callback")
                    end
                    return awaitCleanup()
                end
            end
            assert(time.now() < deadline, "Stock PageBrowser did not render a tile")
            UIManager:scheduleIn(0.05, awaitTile)
        end, debug.traceback)
        if not ok then complete(ok, err) end
    end
    awaitTile()
end

local function checkPreviewRequests(nextStep)
    local note = openBookNote()
    local thumbnail = reader.thumbnail
    local original = rawget(thumbnail, "getPageThumbnail")
    local callbacks, deadlines = {}, {}
    local function assertDeadline(action, active)
        local matched = 0
        for _, task in ipairs(UIManager._task_queue) do
            if task.action == action then matched = matched + 1 end
        end
        assert(matched == (active and 1 or 0), "Page preview deadline did not follow its batch")
    end
    thumbnail.getPageThumbnail = function(_, page, _width, _height, batch, callback)
        local preview = note._book_passage
        callbacks[#callbacks + 1] = callback
        deadlines[#callbacks] = assert(batch.timeout or preview.page_timeout)
        assert(pendingPageRequest(preview) == batch and preview.page == page)
        assertDeadline(deadlines[#callbacks], true)
    end
    local late_tile = setmetatable({}, { __index = function() error("Obsolete preview tile was read") end })
    local ok, result = xpcall(function()
        click(note.button_table, "view_note_page")
        local preview = assert(note._book_passage)
        local first = assert(pendingPageRequest(preview))
        local next_page = reader.document:getNextPage(preview.page)
        preview:onNextPage()
        if next_page == 0 then
            assert(pendingPageRequest(preview) == first, "Turning at the end replaced the current request")
            next_page = preview.page
            preview:loadPage(next_page)
        end
        local second = assert(pendingPageRequest(preview))
        assert(#callbacks == 2 and second ~= first and preview.page == next_page)
        assertDeadline(deadlines[1], false)
        callbacks[1](late_tile, first, true)
        assert(pendingPageRequest(preview) == second and not preview.image, "Late tile replaced the current request")
        callbacks[2](nil, second, true)
        assertDeadline(deadlines[2], false)
        assert(not preview.image and not pendingPageRequest(preview) and not preview.page_timeout
            and preview.status.text == "Unable to display page. Tap to retry.")
        preview:onTap()
        assert(#callbacks == 3 and pendingPageRequest(preview), "Failed thumbnail could not be retried")
        return preview
    end, debug.traceback)
    thumbnail.getPageThumbnail = original
    if not ok then error(result, 0) end
    local preview, batch = result, pendingPageRequest(result)
    local screen = Device.screen
    local mode = screen:getRotationMode()
    UIManager:broadcastEvent(Event:new("SetRotationMode", (mode + 1) % 4))
    UIManager:nextTick(function()
        local rotated, err = xpcall(function()
            checkClosed(preview, "Rotated page preview")
            callbacks[3](late_tile, batch, true)
            assertDeadline(deadlines[3], false)
            assert(not preview.image and not pendingPageRequest(preview) and not preview.page_timeout)
            assert(not note._book_passage, "Rotated preview retained its owner's slot")
            if UIManager:isWidgetShown(note) then note:onClose() end
            UIManager:broadcastEvent(Event:new("SetRotationMode", mode))
            assert(top() == reader and screen:getRotationMode() == mode)
            print("Page preview retry, obsolete result and rotation passed")
            -- The simulated worker stores callbacks that would already have
            -- returned in the reader. Release the fixture's own references.
            note, preview, callbacks, deadlines = nil, nil, nil, nil
            return nextStep()
        end, debug.traceback)
        if not rotated then complete(rotated, err) end
    end)
end

return checkPageBrowser, checkPreviewRequests
