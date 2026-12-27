local UIManager = require("ui/uimanager")
local Font = require("ui/font")
local Size = require("ui/size")
local Button = require("ui/widget/button")
local TextWidget = require("ui/widget/textwidget")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local _ = require("gettext")
local Windows = require("vocab_windows")
local Layout = require("kindle_action_layout")
local touchTarget = Layout.target

local function buildActions(self, close)
    local buttons = {}

    if self.getSaveContextButton then
        table.insert(buttons, { self:getSaveContextButton(close) })
    end

    if self.showSyncSettings then
        table.insert(buttons, {
            {
                id = "cloud_sync",
                text = _("Cloud sync"),
                callback = function()
                    self:showSyncSettings(close)
                end,
            },
        })
    end

    if self._view_mode == "list" then
        table.insert(buttons, {
            {
                text = _("Select all"),
                callback = function()
                    close()
                    self:_selectAll()
                end,
            },
        })
    end

    table.insert(buttons, {
        {
            text = _("Reset all progress"),
            callback = function()
                close()
                Windows.confirm(self, ConfirmBox:new{
                    text = _("Reset progress of all words?"),
                    ok_text = _("Reset"),
                    ok_callback = function()
                        self:_resetProgress()
                    end,
                })
            end,
        },
    })
    return buttons
end

local function measureButtons(self, buttons)
    local target = touchTarget()
    local inner_width = target
    local button_face = Font:getFace("cfont", 18)
    for _, row in ipairs(buttons) do
        local button = row[1]
        local label = TextWidget:new{
            text = button.checked_func and button.text .. Button.checkmark or button.text,
            face = button_face,
        }
        inner_width = math.max(inner_width, label:getSize().w + 2 * Size.padding.large)
        label:free()
        button.close_on_tap = true
        button.align = "left"
        button.font_size = 18
        button.font_bold = false
        button.height = target - 2 * Size.padding.buttontable
    end
    local gap = Size.margin.default
    local width = math.min(self._float_w - 2 * gap,
        inner_width + 2 * (Size.border.window + Size.padding.button))
    return width
end

return function(vbw)
    function vbw:onShowMenu()
        if self._actions_menu then return end
        local dialog
        local buttons = buildActions(self, function() UIManager:close(dialog) end)
        local width = measureButtons(self, buttons)
        dialog = ButtonDialog:new{
            width = width,
            buttons = buttons,
            dismissable = true,
            onCloseWidget = function(closing)
                if self._actions_menu == closing then self._actions_menu = nil end
                UIManager:setDirty(nil, function()
                    return "ui", closing.movable.dimen
                end)
            end,
        }
        local layout = package.loaded.kindle_action_layout
        if layout then
            layout.attachTitleMenu(dialog, self.title_bar, self)
        end
        Windows.show(self, dialog, "_actions_menu")
    end
end
