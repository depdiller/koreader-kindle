local ExportChat = {}

-- Export chat to text format
function ExportChat:exportChatAsText(document_path, chat_id)
    local chat = self:getChatById(document_path, chat_id)
    if not chat then return nil end

    local result = {}
    table.insert(result, "Chat: " .. chat.title)
    table.insert(result, "Date: " .. os.date("%Y-%m-%d %H:%M", chat.timestamp))
    table.insert(result, "Document: " .. chat.document_path)
    table.insert(result, "Model: " .. (chat.model or "Unknown"))

    -- Include launch context if available (for general chats launched from a book)
    if chat.launch_context and chat.launch_context.title then
        local launch_info = "Launched from: " .. chat.launch_context.title
        if chat.launch_context.author then
            launch_info = launch_info .. " by " .. chat.launch_context.author
        end
        table.insert(result, launch_info)
    end

    table.insert(result, "")

    -- Format messages
    for _, msg in ipairs(chat.messages) do
        local role = msg.role:gsub("^%l", string.upper)
        local content = msg.content

        -- Skip context messages in export by default
        if not msg.is_context then
            table.insert(result, role .. ": " .. content)
            table.insert(result, "")
        end
    end

    return table.concat(result, "\n")
end

-- Export chat to markdown format
function ExportChat:exportChatAsMarkdown(document_path, chat_id)
    local chat = self:getChatById(document_path, chat_id)
    if not chat then return nil end

    local result = {}
    table.insert(result, "# " .. chat.title)
    table.insert(result, "**Date:** " .. os.date("%Y-%m-%d %H:%M", chat.timestamp))
    table.insert(result, "**Document:** " .. chat.document_path)
    table.insert(result, "**Model:** " .. (chat.model or "Unknown"))

    -- Include launch context if available (for general chats launched from a book)
    if chat.launch_context and chat.launch_context.title then
        local launch_info = "**Launched from:** " .. chat.launch_context.title
        if chat.launch_context.author then
            launch_info = launch_info .. " by " .. chat.launch_context.author
        end
        table.insert(result, launch_info)
    end

    table.insert(result, "")

    -- Format messages
    for _, msg in ipairs(chat.messages) do
        local role = msg.role:gsub("^%l", string.upper)
        local content = msg.content

        -- Skip context messages in export by default
        if not msg.is_context then
            table.insert(result, "### " .. role)
            table.insert(result, content)
            table.insert(result, "")
        end
    end

    return table.concat(result, "\n")
end

-- Unified export method using Export module (respects user settings)
-- @param document_path string document path
-- @param chat_id string chat ID
-- @param content string "full" | "qa" | "response" (what to include)
-- @param style string "markdown" | "text" (how to format)
-- @return string formatted export text
function ExportChat:exportChat(document_path, chat_id, content, style)
    local chat = self:getChatById(document_path, chat_id)
    if not chat then return nil end

    local Export = require("koassistant_export")
    local data = Export.fromSavedChat(chat)
    return Export.format(data, content, style)
end

return ExportChat
