local Font = require("ui/font")
local Screen = require("device").screen
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local function selectBooks(widget, only)
    for _, item in pairs(widget.item_table) do
        local selected = not only or item == only
        if item.checked_func() ~= selected then item.callback() end
    end
    widget:onGoToPage(widget.show_page)
end

local function selectPage(widget, selected)
    for _, content in pairs(widget.main_content) do
        local item = content.item
        if item and item.checked_func() ~= selected then item.callback() end
    end
    widget:onGoToPage(widget.show_page)
end

local function measure(buttons, target)
    local button_face = Font:getFace("cfont", 18)
    local inner_width = target
    for _, line in ipairs(buttons) do
        local button = line[1]
        local text = TextWidget:new{ text = button.text, face = button_face }
        inner_width = math.max(inner_width, text:getSize().w + 2 * Size.padding.large)
        text:free()
        button.align = "left"
        button.font_size = 18
        button.font_bold = false
        button.height = target - 2 * Size.padding.buttontable
    end
    return math.min(math.floor(Screen:getWidth() * 0.94),
        inner_width + 2 * (Size.border.window + Size.padding.button))
end

return function(ButtonDialog, sort_widget, sort_item, onSuccess)
    local dialog
    local function action(id, text, callback)
        return {{
            id = id,
            text = text,
            callback = function()
                UIManager:close(dialog)
                callback()
            end,
        }}
    end
    local buttons = {
        action("change_title", _("Change book title"), function()
            sort_widget.show_parent:showChangeBookTitleDialog(sort_item, onSuccess, sort_widget)
        end),
        action("select_only", _("Select only this book"), function() selectBooks(sort_widget, sort_item) end),
        action(nil, _("Select all books"), function() selectBooks(sort_widget) end),
        action("select_page", _("Select all books on this page"), function() selectPage(sort_widget, true) end),
        action("deselect_page", _("Deselect all books on this page"), function() selectPage(sort_widget, false) end),
    }
    local row
    for _, widget in ipairs(sort_widget.main_content) do
        if widget.item == sort_item then
            row = widget[1].dimen
            break
        end
    end
    local layout = package.loaded.kindle_action_layout
    local target = layout and layout.target() or Screen:scaleBySize(48)
    dialog = ButtonDialog:new{ width = measure(buttons, target), buttons = buttons }
    if layout and row then
        local title = sort_widget.title_bar.dimen
        layout.attach(dialog, row, { prefer_down = true, parents = { title, row } })
    end
    local windows = package.loaded.vocab_windows
    if windows then windows.show(sort_widget, dialog) else UIManager:show(dialog) end
end
