local ChatGPTViewer = require("koassistant_chatgptviewer")
local InfoMessage = require("ui/widget/infomessage")
local Request = require("koassistant_request")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local answerWindows = require("koassistant_ui.answer_windows")
local captureVocabularySource = require("koassistant.dialogs.vocabulary")
local createTempConfig = require("koassistant.dialogs.prompts").copy
local handleLocalAction = require("koassistant.dialogs.local_action")
local identifyBook = require("koassistant.dialogs.book_metadata")
local newAnswer = require("koassistant_answer")
local showCached = require("koassistant.dialogs.cached_result")
local showGeneratedXray = require("koassistant.dialogs.xray_generated")
local showWiki = require("koassistant.dialogs.wiki")

return function(ports, executeActionForResult)
    local CONFIGURATION, firstAnswer = ports.configuration, ports.firstAnswer
    local handlePredefinedPrompt, showResponseDialog = ports.prompt, ports.showResponse
    -- Execute an action directly without showing the intermediate dialog
    -- Used for quick actions from highlight menu
    -- @param ui table: The UI instance
    -- @param action table: The action object (already resolved)
    -- @param highlighted_text string: The highlighted text
    -- @param configuration table: The configuration table
    -- @param plugin table: The plugin instance
    -- @param source_widget table|nil: Window that local X-Ray search can close before searching the book
    local function executeDirectAction(ui, action, highlighted_text, configuration, plugin, previous_viewer, vocabulary_entry, source_widget)
        local logger = require("logger")

        if not action then
            logger.err("KOAssistant: executeDirectAction called without action")
            UIManager:show(InfoMessage:new{
                text = _("Error: No action specified"),
                timeout = 2
            })
            return
        end

        local default_key = ChatGPTViewer.nearbyDefaultKey(action)
        if not previous_viewer and default_key and plugin and plugin.settings and configuration and configuration.features then
            local defaults = plugin.settings:readSetting("reading_request_nearby") or {}
            local features = configuration.features
            local nearby = features._original_context or features.dictionary_context
            if defaults[default_key] ~= nil and ChatGPTViewer.hasNearbyText(highlighted_text, nearby) then
                local request = createTempConfig({}, configuration)
                ChatGPTViewer.setRequestNearby(request.features, nearby, defaults[default_key])
                configuration = request
            end
        end

        logger.info("KOAssistant: Executing quick action - " .. (action.text or action.id))
        logger.info("KOAssistant: executeDirectAction - configuration.features.book_metadata=",
                   configuration and configuration.features and configuration.features.book_metadata and "present" or "nil")
        if configuration and configuration.features and configuration.features.book_metadata then
            logger.info("KOAssistant: executeDirectAction - book_metadata.title=", configuration.features.book_metadata.title or "nil")
        end

        -- Get document info if available
        local document_path = nil
        local book_metadata = nil

        if ui and ui.document then
            local props = ui.doc_props or {}
            document_path = ui.document.file
            book_metadata = identifyBook(props.display_title or props.title, props.authors, document_path)
        end

        -- Fallback for file browser actions: no open document but book metadata has file path
        local cfg_metadata = configuration and configuration.features and configuration.features.book_metadata
        if not document_path and cfg_metadata and cfg_metadata.file then
            document_path = cfg_metadata.file
        end
        if not book_metadata and cfg_metadata then
            book_metadata = {
                title = cfg_metadata.title or "Unknown",
                author = cfg_metadata.author or "",
            }
        end

        -- Handle local-only actions (no AI call)
        if action.local_handler then
            handleLocalAction(action.local_handler, ui, highlighted_text, document_path, book_metadata, configuration, plugin, source_widget)
            return
        end

        local prior_history = previous_viewer and previous_viewer._message_history
        if prior_history and prior_history._regenerating then return end
        vocabulary_entry = vocabulary_entry or (previous_viewer and previous_viewer._vocabulary_entry)
        local vocabulary_parent = source_widget or (previous_viewer and previous_viewer._vocabulary_parent)
        local features = configuration and configuration.features or {}
        if not vocabulary_entry and Request.needsVocabulary(action, features) then
            vocabulary_entry = captureVocabularySource(highlighted_text, ui, features, cfg_metadata or book_metadata)
        end
        local current = not previous_viewer and firstAnswer(ui)
        local answer = newAnswer(previous_viewer, prior_history, current, source_widget, answerWindows, function(viewer)
            executeDirectAction(ui, action, highlighted_text, configuration, plugin, viewer, vocabulary_entry, vocabulary_parent)
        end)
        local function onComplete(history, temp_config_or_error, partial, stopped)
            local active, stale = answer.finish()
            if stale then return end
            if history then
                answer.replace(active)
                local temp_config = temp_config_or_error
                Request.remember(temp_config, action, ui, plugin, configuration or CONFIGURATION)
                if showGeneratedXray(action, ui, configuration, plugin, book_metadata, CONFIGURATION) then return end
                if showCached(action, plugin, ui, {
                    file = ui and ui.document and ui.document.file or document_path,
                    book_title = book_metadata and book_metadata.title,
                    book_author = book_metadata and book_metadata.author,
                }) then return end
                showResponseDialog(action.text, history, highlighted_text, temp_config, document_path,
                    plugin, book_metadata, nil, ui, vocabulary_entry, vocabulary_parent)
            else
                answer.failure(active, temp_config_or_error, partial, stopped)
            end
        end

        -- Wiki artifact: intercept wiki action to cache as artifact (like X-Ray browser does)
        if action.id == "wiki" and highlighted_text and highlighted_text ~= "" and document_path then
            showWiki(action, highlighted_text, ui, configuration, plugin, book_metadata,
                document_path, answer, executeActionForResult)
            return
        end

        -- Call handlePredefinedPrompt with the action object directly
        -- (avoids re-lookup which fails for special actions not in ActionService cache)
        logger.info("KOAssistant: executeDirectAction calling handlePredefinedPrompt with highlighted_text:", highlighted_text and #highlighted_text or "nil/empty")
        answer.start()
        handlePredefinedPrompt(action, highlighted_text, ui, configuration, nil, plugin, nil, onComplete, book_metadata)
    end
    return executeDirectAction
end
