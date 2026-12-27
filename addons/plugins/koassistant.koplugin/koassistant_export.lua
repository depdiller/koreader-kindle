--[[
    Unified export formatting module for KOAssistant.

    Handles all export formatting with two dimensions:
    - Content: full | qa | response | everything (what to include)
    - Style: markdown | text (how to format)

    Used by: Copy button, Note button, Chat History export, Save to File
]]
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local DebugUtils = require("koassistant_debug_utils")
local FileStorage = require("koassistant_file_storage")
local Format = require("koassistant.notes.export_format")
local Names = require("koassistant.notes.export_names")

local Export = {
    getFilename = Names.getFilename,
    getCacheFilename = Names.getCacheFilename,
    getDirectory = require("koassistant.notes.export_directory"),
}

function Export.format(data, content, style)
    return Format.chat(data, content, style, DebugUtils.truncate)
end

function Export.formatCacheContent(content, metadata, style)
    return Format.artifact(content, metadata, style, os.date)
end

--- Build export data from a MessageHistory object (live chats)
-- @param history MessageHistory instance
-- @param highlighted_text string optional original highlighted text
-- @param book_metadata table optional {title, author} for current book
-- @param books_info table optional array of {title, authors} for multi-book context
-- @return table data suitable for Export.format()
function Export.fromHistory(history, highlighted_text, book_metadata, books_info)
    local messages = history:getMessages() or {}
    local last_msg = history:getLastMessage()

    return {
        messages = messages,
        model = history:getModel(),
        title = history.prompt_action or "Chat",
        date = os.date("%Y-%m-%d %H:%M", history.created_at),
        last_response = last_msg and last_msg.content or "",
        highlighted_text = highlighted_text,
        book_title = book_metadata and book_metadata.title,
        book_author = book_metadata and book_metadata.author,
        books_info = books_info,
    }
end

--- Build export data from a saved chat object (chat history)
-- @param chat table saved chat data from ChatHistoryManager
-- @return table data suitable for Export.format()
function Export.fromSavedChat(chat)
    local messages = chat.messages or {}
    local last_msg = messages[#messages]

    return {
        messages = messages,
        model = chat.model,
        title = chat.title or "Chat",
        date = os.date("%Y-%m-%d %H:%M", chat.timestamp or os.time()),
        document_path = chat.document_path,
        book_title = chat.book_title,
        book_author = chat.book_author,
        books_info = chat.metadata and chat.metadata.books_info,
        highlighted_text = chat.metadata and chat.metadata.original_highlighted_text,
        domain = chat.domain,
        tags = chat.tags,
        launch_context = chat.launch_context,
        last_response = last_msg and last_msg.content or "",
    }
end

--- Save formatted export text to a file
-- @param text string Formatted text to save
-- @param filepath string Full path to the output file
-- @return boolean Success status
-- @return string|nil Error message on failure
function Export.saveToFile(text, filepath)
    if not text or text == "" then
        return false, "No content to export"
    end

    if not filepath or filepath == "" then
        return false, "No file path specified"
    end

    local saved, err = FileStorage.write(filepath, function(write)
        write(text)
    end)
    if not saved then
        logger.warn("Export: Failed to write to file:", filepath, err)
        return false, "Failed to write file: " .. (err or "unknown error")
    end

    logger.info("Export: Successfully saved to:", filepath)
    return true, nil
end

--- Save a chat under its generated name without overwriting existing exports.
function Export.saveChatToFile(text, directory, spec, skip_book_title)
    local extension = spec.style == "markdown" and "md" or "txt"
    local filename = Export.getFilename(spec.book_title, spec.chat_title, spec.timestamp, extension, skip_book_title)
    local base = directory .. "/" .. filename:sub(1, -(#extension + 2))
    local path = base .. "." .. extension
    local suffix = 1
    while lfs.symlinkattributes(path, "mode") do
        suffix = suffix + 1
        path = base .. "_" .. suffix .. "." .. extension
    end
    local saved, err = Export.saveToFile(text, path)
    if saved then return path end
    return nil, err
end

--- Export chat to a file (convenience function combining format + save)
-- @param data table Export data (from fromHistory or fromSavedChat)
-- @param content string Content type: "full" | "qa" | "response" | "everything"
-- @param style string Style type: "markdown" | "text"
-- @param filepath string Full path to output file
-- @return boolean Success status
-- @return string|nil Error message on failure
function Export.exportToFile(data, content, style, filepath)
    local text = Export.format(data, content, style)
    return Export.saveToFile(text, filepath)
end

return Export
