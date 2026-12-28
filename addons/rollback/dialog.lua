local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local LineWidget = require("ui/widget/linewidget")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")

local function version(number)
    return "№" .. number .. (tonumber(number) < 40 and " + Sync" or "")
end

-- ButtonTable adds its own vertical padding to the requested label height.
local function button(id, text, callback)
    return {
        id = id, text = text, callback = callback,
        height = Device.screen:scaleByDPI(64) - 2 * Size.padding.buttontable,
    }
end

return function(current, targets)
    local selected, dialog
    local per_page = 4
    local pages = math.ceil(#targets / per_page)
    local background = LineWidget:new{
        dimen = Device.screen:getSize(), background = Blitbuffer.COLOR_WHITE,
        covers_fullscreen = true,
    }

    local function show(title, rows, dismiss)
        dialog = ButtonDialog:new{
            title = title, buttons = rows, modal = true, title_align = "center",
            tap_close_callback = dismiss,
        }
        UIManager:show(dialog)
    end

    local showPage
    local function confirm(page, target)
        UIManager:close(dialog)
        local function back() showPage(page) end
        local title = "Откатить KOReader с №" .. current .. " на " .. version(target) .. "?\n"
            .. "Данные и настройки синхронизации сохранятся."
        show(title, {{
            button("cancel", "Отмена", function() dialog:onClose() end),
            button("confirm", "Откатить", function()
                selected = target
                UIManager:close(dialog)
                UIManager:close(background)
            end),
        }}, back)
        -- Discard a second tap queued during the E Ink refresh.
        Device.input:inhibitInputUntil(true)
    end

    showPage = function(page)
        local subtitle = pages == 0 and "Нет доступных версий для отката" or "Выберите версию"
        local title = "Сейчас установлен KOReader №" .. current .. "\n" .. subtitle
        local rows = {}
        for i = (page - 1) * per_page + 1, math.min(page * per_page, #targets) do
            local target = targets[i]
            rows[#rows + 1] = { button(target, version(target), function() confirm(page, target) end) }
        end
        if pages > 1 then
            title = title .. " · " .. page .. " из " .. pages
            local navigation = {}
            local function link(id, text, destination)
                navigation[#navigation + 1] = button(id, text, function()
                    UIManager:close(dialog)
                    showPage(destination)
                end)
            end
            if page > 1 then link("previous", "Назад", page - 1) end
            if page < pages then link("next", "Далее", page + 1) end
            rows[#rows + 1] = navigation
        end
        local cancel = pages == 0 and "Закрыть" or "Отмена"
        rows[#rows + 1] = { button("cancel", cancel, function() dialog:onClose() end) }
        show(title, rows, function() UIManager:close(background) end)
    end

    UIManager:show(background, "full")
    showPage(1)
    assert(UIManager:run() == 0, "rollback picker interrupted")
    return selected
end
