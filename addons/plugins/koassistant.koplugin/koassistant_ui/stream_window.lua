local InputText = require("ui/widget/inputtext")
local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local ActionGrid = require("koassistant_ui.action_grid")
local UIConstants = require("koassistant_ui.constants")
local Device = require("device")
local Screen = Device.screen
local Size = require("ui/size")

--- Custom InputText class for showing streaming responses
--- Keeps automatic updates in a bounded ui refresh and supports manual scrolling.
local StreamText = InputText:extend{}

function StreamText:addChars(chars)
    self.readonly = false                           -- widget is inited with `readonly = true`
    InputText.addChars(self, chars)                 -- can only add text by our method
end

function StreamText:initTextBox(text, char_added)
    local measuring = self.for_measurement_only
    self.for_measurement_only = true
    InputText.initTextBox(self, text, char_added)
    self.for_measurement_only = measuring
    if not measuring then
        -- The inner scroll widget must still request a repaint for manual input.
        self.text_widget.for_measurement_only = false
        UIManager:setDirty(self.parent, function() return "ui", self.dimen end)
    end
end

function StreamText:scrollToBottom()
    local scroll = self.text_widget
    local measuring = scroll.for_measurement_only
    -- The caller already queued a ui refresh for the new text or scroll button.
    scroll.for_measurement_only = true
    InputText.scrollToBottom(self)
    scroll.for_measurement_only = measuring
end

local StreamDialog = InputDialog:extend{}

function StreamDialog:_addScrollButtons(nav_bar)
    InputDialog._addScrollButtons(self, nav_bar)
    local height = ActionGrid.buttonHeight()
    for _, button in ipairs(self.buttons[1]) do
        button.height = height
    end
end

local function getLayout(large_dialog, autoscroll_on, autoscroll_off)
    local width = UIConstants.CHAT_WIDTH()
    local target = ActionGrid.target()
    local chrome_height = Screen:scaleBySize(120) + math.max(0, target - Screen:scaleBySize(38))
    local text_height = (large_dialog and UIConstants.CHAT_HEIGHT() or UIConstants.COMPACT_DIALOG_HEIGHT())
        - chrome_height
    local button_room = width - 2 * Size.padding.default - 3 * Size.line.medium
    local status_width = math.max(ActionGrid.labelWidth(autoscroll_on), ActionGrid.labelWidth(autoscroll_off))
    local scroll_width = math.min(button_room - 3 * target,
        math.max(math.floor(button_room / 3), status_width + 2 * Size.margin.default))
    local stop_width = math.floor((button_room - scroll_width) / 3)
    return width, text_height, stop_width, scroll_width
end

local function manual(widget, method, stop)
    local original = widget[method]
    if not original then return end
    widget[method] = function(self, ...)
        stop()
        return original(self, ...)
    end
end

local function hookManualScroll(streamDialog, turnOffAutoScroll)
    local input = streamDialog._input_widget
    manual(input, "scrollUp", turnOffAutoScroll)
    manual(input, "scrollDown", turnOffAutoScroll)

    -- Hook the inner ScrollTextWidget for swipe, device key, and pan scrolling.
    -- Swipes and device keys dispatch directly to the inner widget (bypassing
    -- InputText), calling scrollText(). Pan/drag calls onPanReleaseText().
    -- The inner widget is recreated on every setText(), so we hook initTextBox
    -- to re-apply hooks to each new instance.
    local function hookInnerWidget(input_widget)
        local inner = input_widget.text_widget
        if not inner then return end

        -- Manual scrolling belongs to this stream, not to the reader's
        -- periodic page-cleaning cycle. Leave the counter for the next page.
        local update = inner.updateScrollBar
        if update then
            inner.updateScrollBar = function(widget, partial, ...)
                if partial and UIManager:isWidgetShown(streamDialog) then
                    local low, high = widget.text_widget:getVisibleHeightRatios()
                    if low ~= widget.prev_low or high ~= widget.prev_high then
                        UIManager:avoidFlashOnNextRepaint()
                    end
                end
                return update(widget, partial, ...)
            end
        end

        manual(inner, "scrollText", turnOffAutoScroll)
        manual(inner, "onPanReleaseText", turnOffAutoScroll)
        -- Page-up at the first page never reaches scrollText.
        manual(inner, "onScrollUp", turnOffAutoScroll)
    end

    local init = input.initTextBox
    input.initTextBox = function(widget, ...)
        init(widget, ...)
        hookInnerWidget(widget)
    end
    hookInnerWidget(input)
end

return {
    Text = StreamText,
    Dialog = StreamDialog,
    layout = getLayout,
    hookManualScroll = hookManualScroll,
}
