local ActionMenu = require("koassistant_ui.action_menu")
local ButtonDialog = require("ui/widget/buttondialog")
local ChatGPTViewer = require("koassistant_chatgptviewer")
local Composer = require("koassistant_ui.reply_composer")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Screen = require("device").screen
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

return function(session, config, initial_input, input_context, buttons)
    local configuration, plugin = session.configuration, session.plugin
    local focused, highlighted_text = session.focused, session.highlight
    local book_metadata = session.book
    local prompt_type, compose_state = session.prompt_type, session.compose_state
    local is_multi = config and config.features and config.features.is_multi_book_context
    local multi_count = is_multi and config.features.books_info and #config.features.books_info or 0
    local dialog_title = is_multi and multi_count > 0
        and T(_("Multi-Book: %1 books"), multi_count)
        or (focused and _("Ask AI…") or _("KOAssistant Actions"))
    if focused then
        buttons = Composer.focusedButtons(buttons, function()
            ChatGPTViewer.showRequestOptions(highlighted_text, configuration.features._compose_nearby_text,
                configuration.features._compose_include_nearby, {
                    composer = session.dialog,
                    book = book_metadata,
                    apply = function(include) configuration.features._compose_include_nearby = include end,
                })
        end)
    end
    session.dialog = InputDialog:new{
        title = dialog_title,
        input = initial_input or "",
        input_hint = focused and _("Ask a question about this passage")
            or _("Type your question or additional instructions for any action..."),
        input_type = "text",
        buttons = buttons,
        use_available_height = focused,
        input_height = 6,
        allow_newline = true,
        input_multiline = true,
        text_height = not focused and 300 or nil,
        -- Settings icon in title bar — opens anchored gear menu
        title_bar_left_icon = not focused and "appbar.settings" or nil,
        title_bar_left_icon_tap_callback = function()
            local height = require("koassistant_ui.action_grid").buttonHeight()
            local gear_menu
            gear_menu = ButtonDialog:new{
                buttons = {
                    {{ text = _("Quick Settings…"), height = height, align = "left", font_bold = false,
                        callback = function()
                        UIManager:close(gear_menu)
                        session.dialog:onCloseKeyboard()
                        if plugin then
                            plugin:onKOAssistantAISettings(function()
                                plugin:updateConfigFromSettings()
                                session.refresh()
                            end)
                        end
                    end }},
                    {{ text = _("Choose and Sort Actions…"), height = height, align = "left", font_bold = false,
                        callback = function()
                        UIManager:close(gear_menu)
                        session.dialog:onCloseKeyboard()
                        if not plugin then return end
                        local PromptsManager = require("koassistant_ui.prompts_manager")
                        PromptsManager:new(plugin):showInputActionsManager(input_context, function()
                            -- Defer refresh to next tick so sorting manager is fully removed first
                            UIManager:nextTick(function()
                                session.refresh()
                            end)
                        end)
                    end }},
                    {{ text = session.show_all and _("Show Fewer Actions") or _("Show More Actions…"), height = height, align = "left", font_bold = false,
                        callback = function()
                        UIManager:close(gear_menu)
                        session.show_all = not session.show_all
                        session.refresh()
                    end }},
                },
                shrink_unneeded_width = true,
            }
            local keyboard_height = session.dialog:isKeyboardVisible() and session.dialog._input_widget:getKeyboardDimen().h or 0
            ActionMenu.show(session.dialog, gear_menu, session.dialog.title_bar.left_button.dimen, {
                prefer_down = true, titlebar = session.dialog.title_bar,
                viewport_bottom = Screen:getHeight() - keyboard_height,
            })
        end,
    }

    -- Add close X to title bar (InputDialog doesn't natively pass close_callback to TitleBar)
    -- Also use regular weight font for title (default x_smalltfont is NotoSans-Bold)
    local Font = require("ui/font")
    session.dialog.title_bar.close_callback = function()
        if UIManager:isWidgetShown(session.dialog) then UIManager:close(session.dialog) end
    end
    session.dialog.title_bar.title_face = Font:getFace("smallinfofont")
    session.dialog.title_bar:init()

    -- Lighter input field border (default is COLOR_DARK_GRAY; use mid-gray for subtlety)
    local Blitbuffer = require("ffi/blitbuffer")
    session.dialog._input_widget._frame_textwidget.color = Blitbuffer.COLOR_GRAY

    -- Enable tap-outside-to-close (InputDialog's onCloseDialog looks for id="close" button
    -- which we removed; override to close directly)
    session.dialog.onCloseDialog = function()
        if UIManager:isWidgetShown(session.dialog) then UIManager:close(session.dialog) end
        return true
    end

    local function reflowInputDialog()
        if session.dialog.screen_width ~= Screen:getWidth() or session.dialog.screen_height ~= Screen:getHeight() then
            session.refresh()
        end
    end
    local function scheduleReflow()
        -- ReaderView updates the screen during the broadcast. Reopening in its handler
        -- would insert another dialog into the same broadcast.
        UIManager:unschedule(reflowInputDialog)
        UIManager:nextTick(reflowInputDialog)
    end
    session.dialog.onScreenResize = scheduleReflow
    session.dialog.onSetRotationMode = scheduleReflow
    session.dialog.onCloseWidget = function(dialog)
        UIManager:unschedule(reflowInputDialog)
        ActionMenu.close(dialog)
        ChatGPTViewer.closeComposerOverlay(dialog)
        if compose_state.dialog == dialog then compose_state.dialog = nil end
        if plugin and plugin.current_input_dialog == dialog then plugin.current_input_dialog = nil end
        InputDialog.onCloseWidget(dialog)
    end

    -- If a prompt_type is specified, automatically trigger it after dialog is shown
    if prompt_type then
        UIManager:show(session.dialog)
        UIManager:scheduleIn(0.1, function()
            if not UIManager:isWidgetShown(session.dialog) then return end
            UIManager:close(session.dialog)

            -- Find and trigger the corresponding button
            for _idx, row in ipairs(session.dialog.buttons or {}) do
                for _idx2, button in ipairs(row) do
                    if button.prompt_type == prompt_type then
                        button.callback()
                        return
                    end
                end
            end

            -- If no matching prompt found, just close
            UIManager:show(InfoMessage:new{
                text = _("Unknown prompt type: ") .. tostring(prompt_type),
                timeout = 2
            })
        end)
    else
        UIManager:show(session.dialog)
        compose_state.dialog = session.dialog
        if focused and not compose_state.pending then session.dialog:onShowKeyboard() end
        -- Store reference so other entry points can close this dialog if needed
        if plugin then
            plugin.current_input_dialog = session.dialog
        end
    end
    return session.dialog
end
