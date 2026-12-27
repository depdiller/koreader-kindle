local UIManager = require("ui/uimanager")

local function scheduleForMenu(browser, delay, callback)
    local menu = browser.menu
    UIManager:scheduleIn(delay, function()
        if menu and browser.menu == menu then callback() end
    end)
end

return scheduleForMenu
