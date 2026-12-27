local Active = require("koassistant.viewer.active")
local Compose = require("koassistant_compose")
local UIManager = require("ui/uimanager")
local actionButtons = require("koassistant.dialogs.action_buttons")
local artifactButton = require("koassistant.dialogs.artifact_button")
local buildTop = require("koassistant.dialogs.toolbar")
local buttonRows = require("koassistant.dialogs.button_rows")
local documentContext = require("koassistant.dialogs.document")
local makeSend = require("koassistant.dialogs.freeform")
local openDialog = require("koassistant.dialogs.input_dialog")

return function(ports)
    local CONFIGURATION = ports.configuration
    local beginAnswer, currentReader = ports.beginAnswer, ports.currentReader
    local function showChatGPTDialog(ui_instance, highlighted_text, config, prompt_type, plugin, book_metadata, initial_input, compose_state)
        -- Use the passed configuration or fall back to the global CONFIGURATION
        local configuration = config or CONFIGURATION
        local focused = configuration.features and configuration.features._focused_composer
        compose_state = compose_state or {}

        -- Close any existing input dialog to prevent duplicates
        -- This handles the case where a new book chat is opened while one is already open
        if plugin and plugin.current_input_dialog then
            UIManager:close(plugin.current_input_dialog)
        end

        -- Consume transient config flags (set by X-Ray browser "Chat about this", etc.)
        -- Must read and clear immediately so they don't persist to subsequent calls
        local hide_artifacts = ((configuration or {}).features or {})._hide_artifacts
        local exclude_action_flags = ((configuration or {}).features or {})._exclude_action_flags
        local is_xray_chat = ((configuration or {}).features or {})._xray_chat_context
        local xray_context_prefix = ((configuration or {}).features or {})._xray_context_prefix
        local show_all_actions = ((configuration or {}).features or {})._show_all_actions or false
        if configuration and configuration.features then
            configuration.features._hide_artifacts = nil
            configuration.features._exclude_action_flags = nil
            configuration.features._xray_chat_context = nil
            configuration.features._xray_context_prefix = nil
            configuration.features._show_all_actions = nil
        end

        -- Log which provider we're using
        local logger = require("logger")
        logger.info("Using AI provider: " .. (configuration.provider or "anthropic"))

        -- Log configuration structure
        if configuration and configuration.features then
            logger.info("Configuration has features")
            if configuration.features.prompts then
                local count = 0
                for k, v in pairs(configuration.features.prompts) do
                    count = count + 1
                    logger.info("  Found configured prompt: " .. k)
                end
                logger.info("Total configured prompts: " .. count)
            else
                logger.warn("No prompts in configuration.features")
            end
        else
            logger.warn("Configuration missing or no features")
        end

        local is_general_context, document_path, launch_context, has_open_book, input_context
        is_general_context, document_path, launch_context, book_metadata, has_open_book, input_context =
            documentContext(configuration, ui_instance, is_xray_chat)
        if not compose_state.source then
            -- A fresh draft owns the screen immediately. Rotation keeps its pending request.
            beginAnswer(ui_instance, currentReader(), Active.current())
            compose_state.source = Compose.source(ui_instance, document_path, currentReader)
        end
        -- A reflow gets fresh callbacks and one shared pending request.
        local session = {
            ports = ports, configuration = configuration, compose_state = compose_state,
            ui = ui_instance, plugin = plugin, book = book_metadata, launch = launch_context,
            path = document_path, focused = focused, highlight = highlighted_text,
            prefix = xray_context_prefix, prompt_type = prompt_type, show_all = show_all_actions,
            emoji = configuration.features and configuration.features.enable_emoji_icons == true,
            domain = configuration.features and configuration.features.selected_domain or nil,
        }
        session.refresh = function()
            if not UIManager:isWidgetShown(session.dialog) then return end
            local current_text = session.dialog:getInputText()
            local overlay = session.dialog._assistant_overlay
            local keyboard_visible = session.dialog:isKeyboardVisible() or (overlay and overlay._assistant_keyboard_visible)
            session.dialog._input_widget:resyncPos()
            local cursor = session.dialog._input_widget.charpos
            UIManager:close(session.dialog)
            -- Re-set transient flags for the reopen
            if configuration and configuration.features then
                if is_xray_chat then configuration.features._xray_chat_context = true end
                if hide_artifacts then configuration.features._hide_artifacts = true end
                if exclude_action_flags then configuration.features._exclude_action_flags = exclude_action_flags end
                if xray_context_prefix then configuration.features._xray_context_prefix = xray_context_prefix end
                if session.show_all then configuration.features._show_all_actions = true end
            end
            local reopened = showChatGPTDialog(ui_instance, highlighted_text, configuration,
                nil, plugin, book_metadata, current_text, compose_state)
            if focused then
                if cursor then reopened._input_widget:moveCursorToCharPos(cursor) end
                if not keyboard_visible then reopened:onCloseKeyboard() end
                if overlay then overlay._assistant_reopen(reopened) end
            end
        end
        local top = buildTop(session, makeSend(session))
        local actions = actionButtons(session, input_context, has_open_book, exclude_action_flags)
        local artifact = artifactButton(session, is_general_context, hide_artifacts)
        return openDialog(session, config, initial_input, input_context, buttonRows(top, actions, artifact))
    end
    return showChatGPTDialog
end
