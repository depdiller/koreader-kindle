local Preview = {}

-- KOReader returns physical page numbers and uses 0 for no neighboring page.
function Preview.pageNumber(page, page_count)
    if type(page) == "number" and page >= 1 and page <= page_count and page % 1 == 0 then
        return page
    end
end

function Preview.neighbor(current, candidate, page_count)
    if candidate ~= current then
        return Preview.pageNumber(candidate, page_count)
    end
end

-- Pages outside a saved source still render, without that source's highlight.
function Preview.rangeOnPage(page, first, last, source_range)
    if page >= first and page <= last then
        return source_range
    end
end

local Requests = {}
Requests.__index = Requests

function Preview.newRequests(thumbnails, scheduler)
    return setmetatable({ thumbnails = thumbnails, scheduler = scheduler }, Requests)
end

function Requests:cancel()
    local batch = self.pending
    if not batch then return end
    -- Clear ownership before canceling. A completion queued for this batch is obsolete.
    self.pending = nil
    self.scheduler:unschedule(batch.timeout)
    self.thumbnails:cancelPageThumbnailRequests(batch)
end

function Requests:start(enqueue, on_result)
    local batch = {}
    local function finish(tile, _, async)
        if self.pending ~= batch then return end
        self:cancel()
        on_result(tile, async)
    end
    batch.timeout = function() finish(nil) end
    self.pending = batch
    self.scheduler:scheduleIn(15, batch.timeout)
    enqueue(batch, finish)
end

return Preview
