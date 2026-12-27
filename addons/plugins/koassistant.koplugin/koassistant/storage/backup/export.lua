local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

local Export = {}

-- Export all chats to a table structure (for v2 JSON backup)
-- Returns a table mapping document paths to their chats and metadata
function Export:exportAllChatsToTable()
    local ChatHistoryManager = require("koassistant_chat_history_manager")
    local chat_manager = ChatHistoryManager:new()

    -- Check if using DocSettings storage
    if not chat_manager:useDocSettingsStorage() then
        logger.warn("BackupManager: exportAllChatsToTable called but not using v2 storage")
        return {}
    end

    local all_chats = {}

    -- Read chat index to find all documents with chats
    local chat_index = chat_manager:getChatIndex()

    -- Export document chats
    for doc_path in pairs(chat_index) do
        -- Check if document still exists
        if lfs.attributes(doc_path, "mode") then
            local success, doc_settings = pcall(ChatHistoryManager.getDocumentSettings, doc_path)
            if success and doc_settings then
                local chats = doc_settings:readSetting("koassistant_chats", {})

                if next(chats) then
                    local count = 0
                    for _ in pairs(chats) do count = count + 1 end
                    -- Get book metadata
                    local doc_props = doc_settings:readSetting("doc_props") or {}

                    all_chats[doc_path] = {
                        chats = chats,
                        book_title = doc_props.title or "",
                        book_author = doc_props.authors or "",
                        chat_count = count,
                    }

                    logger.dbg("BackupManager: Exported", count, "chats from", doc_path)
                end
            else
                logger.warn("BackupManager: Could not open DocSettings for", doc_path)
            end
        else
            logger.dbg("BackupManager: Skipping missing document", doc_path)
        end
    end

    -- Export general chats (chats not tied to a specific document)
    local general_chats = chat_manager:getGeneralChats()
    if #general_chats > 0 then
        -- Convert array to table keyed by ID (matching DocSettings format)
        local general_chats_table = {}
        for _, chat in ipairs(general_chats) do
            general_chats_table[chat.id] = chat
        end

        all_chats["__GENERAL_CHATS__"] = {
            chats = general_chats_table,
            book_title = "",
            book_author = "",
            chat_count = #general_chats,
        }

        logger.dbg("BackupManager: Exported", #general_chats, "general chats")
    end

    -- Export multi-book chats (chats comparing multiple books)
    local multi_book_chats = chat_manager:getMultiBookChats()
    if #multi_book_chats > 0 then
        -- Convert array to table keyed by ID (matching DocSettings format)
        local multi_book_chats_table = {}
        for _idx, chat in ipairs(multi_book_chats) do
            multi_book_chats_table[chat.id] = chat
        end

        all_chats["__MULTI_BOOK_CHATS__"] = {
            chats = multi_book_chats_table,
            book_title = "",
            book_author = "",
            chat_count = #multi_book_chats,
        }

        logger.dbg("BackupManager: Exported", #multi_book_chats, "multi-book chats")
    end

    return all_chats
end

return Export
