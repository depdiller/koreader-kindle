local getPromptContext = require("koassistant.dialogs.prompts").context
local identifyBook = require("koassistant.dialogs.book_metadata")
local logger = require("logger")

return function(configuration, ui_instance, is_xray_chat)
    -- Check if this is a general context chat (no book association)
    -- Use getPromptContext() which properly prioritizes: multi_book > book > general > highlight
    -- This prevents stale is_general_context flags from affecting book context dialogs
    local is_general_context = getPromptContext(configuration) == "general"

    -- Capture book info from KOReader's merged props (includes user edits from Book Info dialog)
    local ui_doc_props = ui_instance and ui_instance.doc_props
    local doc_title = ui_doc_props and (ui_doc_props.display_title or ui_doc_props.title) or nil
    local doc_author = ui_doc_props and ui_doc_props.authors or nil
    -- Normalize multi-author strings (KOReader stores as newline-separated)
    if doc_author and doc_author:find("\n") then
        doc_author = doc_author:gsub("\n", ", ")
    end
    local doc_file = ui_instance and ui_instance.document and ui_instance.document.file or nil

    -- For general context, don't use document_path - these chats are context-free
    -- But capture launch_context so we know where the chat was started from
    local document_path = nil
    local launch_context = nil
    -- Reset book_metadata to allow conditional assignment below
    local book_metadata

    if is_general_context then
        -- General chat: don't associate with a document, but track launch context
        if doc_title and doc_file then
            launch_context = {
                title = doc_title,
                author = doc_author,
                file = doc_file
            }
            logger.info("KOAssistant: General chat launched from book - " .. doc_title)
        else
            logger.info("KOAssistant: General chat with no launch context")
        end
    elseif doc_file then
        -- Document is open, use its metadata and path
        document_path = doc_file
        book_metadata = identifyBook(doc_title, doc_author, document_path)
        logger.info("KOAssistant: Document context - title: " .. (book_metadata.title or "nil") .. ", author: " .. (book_metadata.author or "nil"))
    elseif configuration and configuration.features and configuration.features.book_metadata then
        -- File browser context, use metadata from configuration
        book_metadata = {
            title = configuration.features.book_metadata.title,
            author = configuration.features.book_metadata.author
        }
        -- For file browser context, get the document path from configuration
        if configuration.features.book_metadata.file then
            document_path = configuration.features.book_metadata.file
        end
        logger.info("KOAssistant: File browser context - title: " .. (book_metadata.title or "nil") .. ", author: " .. (book_metadata.author or "nil"))
    else
        logger.info("KOAssistant: No metadata available in either context")
    end
    -- Determine input context for per-context action ordering
    local has_open_book = ui_instance and ui_instance.document ~= nil
    local input_context
    if is_general_context then
        input_context = "general"  -- Uses existing getGeneralMenuActionObjects()
    elseif is_xray_chat then
        input_context = "xray_chat"
    elseif configuration and configuration.features and configuration.features.is_multi_book_context then
        input_context = "multi_book"
    elseif configuration and configuration.features and configuration.features.is_book_context then
        if has_open_book then
            input_context = "book"
        else
            input_context = "book_filebrowser"
        end
    else
        input_context = "highlight"
    end
    return is_general_context, document_path, launch_context, book_metadata, has_open_book, input_context
end
