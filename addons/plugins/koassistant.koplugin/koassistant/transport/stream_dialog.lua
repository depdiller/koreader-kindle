local _ = require("koassistant_gettext")
local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local Font = require("ui/font")
local Device = require("device")
local Screen = Device.screen
local StreamWindow = require("koassistant_ui.stream_window")
local StreamText, StreamDialog = StreamWindow.Text, StreamWindow.Dialog

return function(state, settings, self, controls, closeStreamDialog)
    local autoscroll_on, autoscroll_off = controls.labelOn, controls.labelOff
    local turnOffAutoScroll, turnOnAutoScroll = controls.disable, controls.enable
    local large_dialog = settings and settings.large_stream_dialog ~= false

    local font_size = (settings and settings.response_font_size) or 20
    local auto_scroll = settings and settings.stream_auto_scroll ~= false

    local function getLayout()
        return StreamWindow.layout(large_dialog, autoscroll_on, autoscroll_off)
    end

    local width, text_height, stop_width, scroll_width = getLayout()

    -- Build buttons - always include Autoscroll toggle
    local dialog_buttons = {
        {
            {
                text = _("Stop"),
                id = "close",
                width = stop_width,
                callback = closeStreamDialog,
            },
            {
                -- Button shows current state, click toggles
                text = auto_scroll and autoscroll_on or autoscroll_off,
                id = "scroll_control",
                width = scroll_width,
                font_bold = false,
                callback = auto_scroll and turnOffAutoScroll or turnOnAutoScroll,
            },
        }
    }

    local streamDialog = StreamDialog:new{
        title = _("AI is responding"),
        inputtext_class = StreamText,
        input_face = Font:getFace("infofont", font_size),

        -- size parameters
        width = width,
        text_height = text_height,
        is_movable = not large_dialog,

        -- behavior parameters
        readonly = true,
        fullscreen = false,
        allow_newline = true,
        add_nav_bar = false,
        cursor_at_end = true,
        add_scroll_buttons = true,
        condensed = true,
        auto_para_direction = true,
        scroll_by_pan = true,
        buttons = dialog_buttons,
        onCloseWidget = function(dialog)
            InputDialog.onCloseWidget(dialog)
            if not state.completed and not self.user_interrupted then
                -- Stop callbacks now and finish after UIManager removes the dialog.
                self.user_interrupted = true
                UIManager:nextTick(closeStreamDialog)
            end
        end,
    }

    local function hookManualScroll()
        StreamWindow.hookManualScroll(streamDialog, turnOffAutoScroll)
    end
    hookManualScroll()

    state.streamDialog = streamDialog

    local function resize()
        if state.completed or not UIManager:isWidgetShown(streamDialog) then return end
        if streamDialog.screen_width == Screen:getWidth() and streamDialog.screen_height == Screen:getHeight() then
            return
        end
        local scroll = streamDialog._input_widget.text_widget
        local inner = scroll and scroll.text_widget
        local first_line = inner and inner.vertical_string_list[inner.virtual_line_num]
        local anchor = first_line and first_line.offset

        local resized_width, resized_height, resized_stop, resized_scroll = getLayout()
        streamDialog.width = resized_width
        streamDialog.orig_text_height = resized_height
        dialog_buttons[1][1].width = resized_stop
        local scroll_button = dialog_buttons[1][2]
        scroll_button.width = resized_scroll
        scroll_button.text = state.auto_scroll_active and autoscroll_on or autoscroll_off
        scroll_button.callback = state.auto_scroll_active and turnOffAutoScroll or turnOnAutoScroll
        streamDialog:reinit()
        hookManualScroll()

        controls.restore(streamDialog._input_widget, anchor)
    end
    return resize
end
