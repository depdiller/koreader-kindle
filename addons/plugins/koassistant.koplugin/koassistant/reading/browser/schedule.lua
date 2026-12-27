local UIManager = require("ui/uimanager")

local function scheduleForMenu(browser, delay, callback)
    local menu = browser.menu
    if not browser:_ownsMenu(menu) then return end
    local items = menu.item_table
    UIManager:scheduleIn(delay, function()
        -- Resolve the owner here so queued work cannot retain a released reader.
        if not browser:_ownsMenu(menu) or menu.item_table ~= items then return end
        callback()
    end)
end

return scheduleForMenu
