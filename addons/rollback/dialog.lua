local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local Font = require("ui/font")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local LineWidget = require("ui/widget/linewidget")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")

local function version(number)
    return "v2025.10-" .. number
end

local function button(id, text, callback)
    return {
        id = id, text = text, callback = callback,
        height = Device.screen:scaleByDPI(64) - 2 * Size.padding.buttontable,
    }
end

-- Keep the whole row as one native button. Dates have no input handler.
local function addDate(row, date)
    local label = row.label_widget
    local stamp = TextWidget:new{
        text = date, face = Font:getFace("xx_smallinfofont"), fgcolor = Blitbuffer.COLOR_DARK_GRAY,
    }
    local gap = row.label_container.dimen.w - stamp:getSize().w - label:getSize().w
    if gap < Size.padding.fullscreen then
        stamp:free()
        return
    end
    row.label_container[1] = HorizontalGroup:new{label, HorizontalSpan:new{width = gap}, stamp}
end

return function(current, targets, dates)
    local selected, dialog
    local per_page = 6
    local pages = math.ceil(#targets / per_page)
    local background = LineWidget:new{
        dimen = Device.screen:getSize(), background = Blitbuffer.COLOR_WHITE,
        covers_fullscreen = true,
    }

    local function show(title, info, rows, dismiss)
        local panel
        local function guard(action)
            return function()
                if panel ~= dialog or UIManager:getTopmostVisibleWidget() ~= panel then return end
                action()
            end
        end
        for _, row in ipairs(rows) do
            for _, item in ipairs(row) do item.callback = guard(item.callback) end
        end
        panel = ButtonDialog:new{
            title = title, buttons = rows, modal = true, width_factor = 0.80,
            use_info_style = false, title_align = "center", title_face = Font:getFace("smalltfont"),
            title_padding = Size.padding.fullscreen, title_margin = 0,
            tap_close_callback = guard(dismiss),
        }
        panel:addWidget(TextBoxWidget:new{
            text = info, width = panel:getAddedWidgetAvailableWidth(), not_focusable = true,
            face = Font:getFace("x_smallinfofont"), alignment = "center",
        })
        for _, row in ipairs(rows) do
            local item = row[1]
            if item.menu_style and dates[item.id] then addDate(panel:getButtonById(item.id), dates[item.id]) end
        end
        dialog = panel
        UIManager:show(panel)
    end

    local showPage
    local function confirm(page, target)
        UIManager:close(dialog)
        local info = "Current version  " .. version(current) .. "\n"
        if tonumber(target) < 40 then
            info = info .. "Keeps your settings and vocabulary sync."
        else
            info = info .. "Keeps your books and settings."
        end
        show("Roll back to " .. version(target) .. "?", info, {{
            button("cancel", "Cancel", function() dialog:onClose() end),
            button("confirm", "Roll back", function()
                selected = target
                UIManager:close(dialog)
                UIManager:close(background)
            end),
        }}, function() showPage(page) end)
        Device.input:inhibitInputUntil(true)
    end

    showPage = function(page)
        local rows = {}
        local info = "Installed version  " .. version(current)
        if pages == 0 then info = info .. "\nNo earlier versions are available." end
        if pages > 1 then info = info .. "    ·    " .. page .. " of " .. pages end
        for i = (page - 1) * per_page + 1, math.min(page * per_page, #targets) do
            local target = targets[i]
            local item = button(target, version(target), function() confirm(page, target) end)
            item.menu_style = true
            rows[#rows + 1] = { item }
        end
        local cancel = button("cancel", pages == 0 and "Close" or "Cancel", function() dialog:onClose() end)
        if pages > 1 then
            local function link(id, text, destination)
                local item = button(id, text, function()
                    UIManager:close(dialog)
                    showPage(destination)
                end)
                item.enabled = destination >= 1 and destination <= pages
                return item
            end
            rows[#rows + 1] = {link("previous", "Newer", page - 1), cancel, link("next", "Older", page + 1)}
        else
            rows[#rows + 1] = {cancel}
        end
        show("Roll back KOReader", info, rows, function() UIManager:close(background) end)
    end

    UIManager:show(background, "full")
    showPage(1)
    assert(UIManager:run() == 0, "rollback picker interrupted")
    return selected
end
