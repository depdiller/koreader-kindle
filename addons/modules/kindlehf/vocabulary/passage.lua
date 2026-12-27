-- Navigation and request ownership. The view and reader adapters keep the
-- thumbnail cache, rendering, event translation and window stack out of here.
return function(Passage, ports)
    function Passage:loadPage(page)
        if not ports.active(self) then return true end
        if self:viewportChanged() then return self:onClose() end
        self.requests:cancel()
        self.page = page
        if not self:sourceAvailable() then
            self:display(page, nil, false)
            return
        end
        -- Keep the page, its number and the arrow styling together until a new
        -- frame arrives. The input handlers still step from the latest request.
        if not self.image then self:loading(page) end
        self.requests:start(function(batch, finish)
            ports.request(self, page, batch, finish)
        end, function(tile, async)
            if self:viewportChanged() then return self:onClose() end
            if async and not self.image then ports.waitForVSync() end
            local available = self:sourceAvailable()
            self:display(page, available and tile or nil, available)
        end)
    end

    function Passage:neighbor(direction)
        return ports.neighbor(self, direction)
    end

    function Passage:turn(direction)
        if not ports.active(self) then return true end
        if self:viewportChanged() then return self:onClose() end
        if not self:sourceAvailable() then
            self.requests:cancel()
            self:display(self.page, nil, false)
        else
            local page = self:neighbor(direction)
            if page then self:loadPage(page) end
        end
        return true
    end

    function Passage:onCloseWidget()
        self.requests:cancel()
        self:releasePage()
    end
end
