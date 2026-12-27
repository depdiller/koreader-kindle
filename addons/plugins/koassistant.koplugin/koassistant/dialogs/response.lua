local Active = require("koassistant.viewer.active")
local ChatGPTViewer = require("koassistant_chatgptviewer")
local ChatHistoryManager = require("koassistant_chat_history_manager")
local _ = require("koassistant_gettext")
local bindHistory = require("koassistant.dialogs.history")
local bindSettings = require("koassistant.dialogs.settings")
local getPromptContext = require("koassistant.dialogs.prompts").context
local makeRecreate = require("koassistant.dialogs.recreate")
local makeReply = require("koassistant.dialogs.reply")
local newChatSave = require("koassistant_chat_save")
local scheduleSave = require("koassistant.dialogs.save").schedule

local function showResponseDialog(CONFIGURATION, title, history, highlightedText, temp_config, document_path,
        plugin, book_metadata, launch_context, ui_instance, vocabulary_entry, vocabulary_parent, can_save)
    local result_features = (temp_config or CONFIGURATION).features or {}
    if highlightedText and highlightedText ~= "" and not (result_features.is_book_context
            or result_features.is_multi_book_context or result_features.translate_view
            or result_features.compact_view or result_features.dictionary_view)
            and (title == _("Explain") or title == _("Chat")) then
        result_features._assistant_passage_preview = true
    end
    -- Dictionary answers suppress debug output even when chat diagnostics are enabled.
    local config_for_text = temp_config or CONFIGURATION
    if config_for_text and config_for_text.features and (config_for_text.features.compact_view or config_for_text.features.dictionary_view) then
        -- Don't modify the original config, just note that debug should be off
        -- The createResultText will check show_debug_in_chat in the config
        -- We'll handle this by passing a modified config
        config_for_text = {}
        for k, v in pairs(temp_config or CONFIGURATION) do
            config_for_text[k] = v
        end
        config_for_text.features = {}
        for k, v in pairs((temp_config or CONFIGURATION).features or {}) do
            config_for_text.features[k] = v
        end
        config_for_text.features.show_debug_in_chat = false
    end
    local result_text = history:createResultText(highlightedText, config_for_text)
    -- Initialize chat history manager
    local chat_history_manager = ChatHistoryManager:new()
    local writer = newChatSave(chat_history_manager, ui_instance, history, {
        highlight = highlightedText, book = book_metadata, launch = launch_context,
    })

    -- Keep the viewer that supplied a nested request visible underneath its result.
    Active.closeAbove(vocabulary_parent)

    -- Forward declare for mutual reference
    local chatgpt_viewer
    local recreate_func = makeRecreate(history, highlightedText)

    -- Check if compact view should be used
    local use_compact_view = temp_config and temp_config.features and temp_config.features.compact_view
    -- Check if dictionary view should be used (full-size with dictionary buttons)
    local use_dictionary_view = temp_config and temp_config.features and temp_config.features.dictionary_view
    -- Check if minimal buttons should be used (for dictionary popup lookups)
    local use_minimal_buttons = temp_config and temp_config.features and temp_config.features.minimal_buttons
    -- Check if translate view should be used
    local use_translate_view = temp_config and temp_config.features and temp_config.features.translate_view
    local translate_hide_quote = temp_config and temp_config.features and temp_config.features.translate_hide_quote

    -- For translate view, use special text formatting
    local display_text = result_text
    if use_translate_view then
        display_text = history:createTranslateViewText(highlightedText, translate_hide_quote)
    end

    -- Debug info should NEVER show in compact/translate view
    -- regardless of the global setting
    local show_debug = false
    if not use_compact_view and not use_dictionary_view and not use_translate_view then
        show_debug = temp_config and temp_config.features and temp_config.features.show_debug_in_chat or false
    end

    -- Get selection data for "Save to Note" feature (only for highlight context)
    -- Must verify context is actually "highlight" to avoid stale data from previous operations
    local selection_data = nil
    local context = getPromptContext(temp_config)
    if context == "highlight" and temp_config and temp_config.features then
        selection_data = temp_config.features.selection_data
    end

    -- Ensure document_path is in configuration for export functionality
    -- This allows ChatGPTViewer to determine chat type (book/general/multi-book)
    if temp_config and document_path then
        temp_config.document_path = document_path
    end

    -- Cache notice is now handled in MessageHistory:createResultText() so it persists through debug toggle

    local book_context = result_features.is_multi_book_context and "__MULTI_BOOK_CHATS__"
        or document_path or "__GENERAL_CHATS__"
    local function getSavedPath()
        local override = result_features.storage_key
        return history.saved_document_path or (override ~= "__SKIP__" and override) or book_context
    end

    local options = {
        title = title,
        text = display_text,
        configuration = temp_config or CONFIGURATION,  -- Pass configuration for debug toggle
        show_debug_in_chat = show_debug,
        compact_view = use_compact_view,  -- Use compact height for dictionary lookups
        dictionary_view = use_dictionary_view,  -- Full-size with dictionary buttons
        minimal_buttons = use_minimal_buttons,  -- Use minimal buttons for dictionary lookups
        translate_view = use_translate_view,  -- Use translate view for translations
        translate_hide_quote = translate_hide_quote,  -- Initial hide state for original text
        _vocabulary_entry = vocabulary_entry,
        _vocabulary_parent = vocabulary_parent,
        selection_data = selection_data,  -- For "Save to Note" feature
        -- Scroll to last question if setting enabled AND this is a follow-up response
        -- First response should always start from top (user needs to read it)
        scroll_to_last_question = (temp_config and temp_config.features and temp_config.features.scroll_to_last_message == true)
            and history and history.getAssistantTurnCount and history:getAssistantTurnCount() > 1,
        -- Set BOTH property names for compatibility:
        -- original_history: used by toggleDebugDisplay, toggleHighlightVisibility, etc.
        -- _message_history: used by expandToFullView for text regeneration
        original_history = history,
        _message_history = history,
        original_highlighted_text = highlightedText,
        _plugin = plugin,  -- For text selection dictionary lookup
        _ui = ui_instance,  -- For text selection dictionary lookup
        _recreate_func = recreate_func, -- For rotation handling
        close_callback = function()
            Active.release(chatgpt_viewer)
        end
    }
    options.onAskQuestion = makeReply(history, temp_config, CONFIGURATION, plugin, highlightedText, writer, document_path, recreate_func)
    bindSettings(options, temp_config, history, plugin)
    bindHistory(options, history, temp_config, highlightedText, book_metadata, document_path, writer, book_context, getSavedPath, chat_history_manager)
    chatgpt_viewer = ChatGPTViewer:new(options)

    Active.show(chatgpt_viewer)

    scheduleSave(writer, temp_config, document_path, history, can_save)
end

return showResponseDialog
