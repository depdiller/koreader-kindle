local ConfigHelper = require("koassistant_config_helper")
local InfoMessage = require("ui/widget/infomessage")
local MessageHistory = require("koassistant_message_history")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local buildUnifiedRequestConfig = require("koassistant.dialogs.request")
local transport = require("koassistant_gpt_query")

return function(showResponseDialog)
    --- Launch a chat about an artifact. Follows the Send button flow:
    --- builds consolidated message with artifact as context, queries AI, opens chat viewer.
    --- @param user_question string The user's typed question
    --- @param artifact_content string The full artifact text
    --- @param artifact_type_name string Display name of the artifact (e.g. "Key Arguments")
    --- @param ui table KOReader UI instance
    --- @param configuration table Plugin configuration
    --- @param plugin table Plugin instance
    --- @param book_metadata table {title, author, file}
    local function launchArtifactChat(user_question, artifact_content, artifact_type_name, ui, configuration, plugin, book_metadata)
        local document_path = book_metadata and book_metadata.file
        local title = (artifact_type_name or _("Artifact")) .. ": " .. _("Chat")

        -- Build system prompt (standard book chat)
        buildUnifiedRequestConfig(configuration, nil, nil, plugin)

        -- Create history with artifact type as prompt_action for title generation
        local history = MessageHistory:new(nil, nil)
        history.prompt_action = artifact_type_name
        history.source_input = user_question

        -- Build consolidated message: book context + artifact framing + artifact content + user question
        local parts = {}

        table.insert(parts, "[Context]")
        if book_metadata and book_metadata.title then
            table.insert(parts, string.format('From "%s"%s',
                book_metadata.title,
                (book_metadata.author and book_metadata.author ~= "") and (" by " .. book_metadata.author) or ""))
            table.insert(parts, "")
        end

        -- Framing prefix (like _xray_context_prefix): explains this is a generated artifact, not book text
        local framing = "(Note: The following is a previously generated " .. (artifact_type_name or "artifact") .. " artifact for this book, not the book text itself.)"
        table.insert(parts, framing)
        table.insert(parts, "")

        table.insert(parts, "Artifact content:")
        table.insert(parts, '"' .. artifact_content .. '"')
        table.insert(parts, "")

        table.insert(parts, "[User Question]")
        table.insert(parts, user_question)

        local consolidated_message = table.concat(parts, "\n")
        history:addUserMessage(consolidated_message, true)

        -- Query AI with the consolidated message
        local function onResponseReady(success, answer, err, reasoning, web_search_used)
            if success and answer then
                -- Add user's visible question and AI response
                history:addUserMessage(user_question, false)
                history:addAssistantMessage(answer, ConfigHelper:getModelInfo(configuration), reasoning, ConfigHelper:buildDebugInfo(configuration), web_search_used)
                showResponseDialog(title, history, nil, configuration, document_path, plugin, book_metadata, nil, ui)
            else
                UIManager:show(InfoMessage:new{
                    text = _("Error: ") .. (err or "Unknown error"),
                    timeout = 3,
                })
            end
        end

        transport.query(history:getMessages(), configuration, onResponseReady, plugin and plugin.settings)
    end
    return launchArtifactChat
end
