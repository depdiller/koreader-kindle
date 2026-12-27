local UIManager = require("ui/uimanager")

local function scheduleForMenu(browser, delay, callback)
    local menu = browser.menu
    UIManager:scheduleIn(delay, function()
        -- Resolve the owner here so queued work cannot retain a released reader.
        -- Cross-search also runs from the library, with no document at all.
        local opening = browser._opening
        if not menu or browser.menu ~= menu or not opening then return end
        local ui = browser.ui
        local document = ui and ui.document
        if not rawequal(ui, opening.ui) or not rawequal(document, opening.document)
                or document and document.file ~= opening.file then return end
        callback()
    end)
end

return scheduleForMenu
