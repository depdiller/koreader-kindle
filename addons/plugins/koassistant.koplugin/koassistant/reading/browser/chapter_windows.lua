local ButtonDialog = require("ui/widget/buttondialog")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

local Windows = {}

local function close(browser, key)
    local widget = browser[key]
    browser[key] = nil
    if widget and UIManager:isWidgetShown(widget) then UIManager:close(widget) end
end

function Windows.dismiss(browser)
    close(browser, "_spoiler_dialog")
    close(browser, "_chapter_picker")
    close(browser, "_search_picker")
end

-- Both forms of the TOC are separate full-screen containers above the browser.
-- A pending tap on a closed container must not navigate the next reader's menu.
function Windows.showPicker(browser, container, picker)
    Windows.dismiss(browser)
    local menu = browser.menu
    local function guard(callback, closing)
        return function(...)
            if browser.menu ~= menu or browser._chapter_picker ~= container
                    or not UIManager:isWidgetShown(container) then return true end
            if not closing and not browser:_ownsMenu(menu) then return true end
            return callback(...)
        end
    end
    picker.onMenuSelect = guard(picker.onMenuSelect)
    picker.onMenuHold = guard(picker.onMenuHold)
    picker.close_callback = guard(function() Windows.dismiss(browser) end, true)
    local on_close = container.onCloseWidget
    container.onCloseWidget = function(widget)
        if browser._chapter_picker == widget then
            browser._chapter_picker = nil
            close(browser, "_spoiler_dialog")
        end
        if on_close then return on_close(widget) end
    end
    browser._chapter_picker = container
    UIManager:show(container)
end

function Windows.confirm(browser, message, reveal, stacked)
    close(browser, "_spoiler_dialog")
    local menu, picker = browser.menu, browser._chapter_picker
    local dialog
    local function dismiss()
        if browser._spoiler_dialog ~= dialog or not UIManager:isWidgetShown(dialog) then return false end
        close(browser, "_spoiler_dialog")
        return browser:_ownsMenu(menu) and browser._chapter_picker == picker
    end
    local cancel = { text = _("Cancel"), callback = dismiss }
    local accept = {
        text = _("Reveal"),
        callback = function()
            if dismiss() then reveal() end
        end,
    }
    dialog = ButtonDialog:new{
        text = message,
        buttons = stacked and {{ cancel }, { accept }} or {{ cancel, accept }},
    }
    local on_close = dialog.onCloseWidget
    dialog.onCloseWidget = function(widget)
        if browser._spoiler_dialog == widget then browser._spoiler_dialog = nil end
        if on_close then return on_close(widget) end
    end
    browser._spoiler_dialog = dialog
    UIManager:show(dialog)
end

return Windows
