local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

return function(settings)
    local Index = {}

    -- Mutex flag to detect/prevent concurrent index updates
    -- Lua is single-threaded but KOReader's event loop can interleave callbacks
    local index_operation_pending = false

    -- Update chat index when chats are saved/deleted
    -- @param document_path: Document path
    -- @param operation: "save" or "delete"
    -- @param chat_id: Chat ID being saved/deleted
    -- @param chats_table: Current chats table (for counting)
    function Index:updateChatIndex(document_path, operation, chat_id, chats_table)
        if not document_path or document_path == "__GENERAL_CHATS__" or document_path == "__MULTI_BOOK_CHATS__" then
            return
        end

        -- Check for concurrent index operations
        -- Lua is single-threaded but callbacks can interleave in KOReader's event loop
        if index_operation_pending then
            logger.warn("KOAssistant: Index update collision detected for " .. document_path ..
                       " (operation: " .. operation .. "). Proceeding anyway but this may cause issues.")
        end
        index_operation_pending = true

        -- G_reader_settings is a global in KOReader
        local index = settings():readSetting("koassistant_chat_index", {})

        -- Count chats in the provided table
        local count = 0
        local chat_ids = {}
        local max_timestamp = 0

        for id, chat in pairs(chats_table) do
            count = count + 1
            table.insert(chat_ids, id)

            -- Track the most recent chat timestamp
            if chat.timestamp and chat.timestamp > max_timestamp then
                max_timestamp = chat.timestamp
            end
        end

        if count > 0 then
            -- Determine the appropriate timestamp
            local timestamp
            if operation == "save" then
                -- Actual modification - use current time
                timestamp = os.time()
            elseif operation == "delete" or operation == "refresh" then
                -- Preserve existing timestamp or use max chat timestamp
                -- This prevents spurious timestamp updates on book open/refresh
                if index[document_path] and index[document_path].last_modified then
                    timestamp = index[document_path].last_modified
                else
                    timestamp = max_timestamp > 0 and max_timestamp or os.time()
                end
            else
                -- Unknown operation - default to current time
                timestamp = os.time()
            end

            -- Document has chats, update index entry
            index[document_path] = {
                count = count,
                last_modified = timestamp,
                chat_ids = chat_ids,
            }

            logger.dbg("Chat index update: operation=" .. operation .. ", timestamp=" ..
                       (operation == "save" and "NEW" or "PRESERVED"))
        else
            -- No chats left, remove from index
            index[document_path] = nil
        end

        settings():saveSetting("koassistant_chat_index", index)
        settings():flush()

        -- Clear mutex flag
        index_operation_pending = false

        logger.info("Updated chat index for: " .. document_path .. " (operation: " .. operation .. ", count: " .. count .. ")")
    end

    -- Get the chat index
    -- @return table of document paths to chat metadata
    function Index:getChatIndex()
        -- G_reader_settings is a global in KOReader
        return settings():readSetting("koassistant_chat_index", {})
    end

    -- Validate chat index on startup
    -- Checks each indexed document's metadata.lua to ensure counts match
    -- Removes orphan entries (documents that no longer exist or have no chats)
    -- This is NOT a full device scan - only validates existing index entries
    function Index:validateChatIndex()
        local index = settings():readSetting("koassistant_chat_index", {})
        local needs_update = false
        local DocSettings = require("docsettings")

        for doc_path, entry in pairs(index) do
            -- Check if document still exists
            if not lfs.attributes(doc_path, "mode") then
                logger.info("KOAssistant: Removing orphan index entry (document gone): " .. doc_path)
                index[doc_path] = nil
                needs_update = true
            else
                -- Verify chat count matches metadata.lua
                local doc_settings = DocSettings:open(doc_path)
                local chats = doc_settings:readSetting("koassistant_chats", {})

                local actual_ids = {}
                local actual_count = 0
                for id in pairs(chats) do
                    actual_count = actual_count + 1
                    table.insert(actual_ids, id)
                end

                if actual_count ~= entry.count then
                    logger.info("KOAssistant: Fixing index count mismatch for: " .. doc_path ..
                               " (index=" .. entry.count .. ", actual=" .. actual_count .. ")")
                    if actual_count == 0 then
                        index[doc_path] = nil
                    else
                        entry.count = actual_count
                        entry.chat_ids = actual_ids
                        -- Preserve existing timestamp
                    end
                    needs_update = true
                end
            end
        end

        if needs_update then
            settings():saveSetting("koassistant_chat_index", index)
            settings():flush()
            logger.info("KOAssistant: Chat index validated and updated")
        else
            logger.dbg("KOAssistant: Chat index validation complete - no changes needed")
        end
    end

    return Index
end
