-- One writer per history. The caller owns scheduling and whether a reply may be saved.
-- Explicit saves choose their title and path. Autosaves reuse the previous chat identity.
return function(store, ui, history, source)
    local function metadata(features)
        return {
            id = history.chat_id,
            book_title = source.book and source.book.title,
            book_author = source.book and source.book.author,
            launch_context = source.launch,
            domain = history.domain,
            original_highlighted_text = source.highlight ~= "" and source.highlight or nil,
            books_info = features and features.is_multi_book_context and features.books_info or nil,
        }
    end

    local function persist(path, config, suggestion, title)
        local fields = metadata(config and config.features)
        if not store:useDocSettingsStorage() then
            return store:saveChat(path, title or suggestion, history, fields)
        end

        local id = fields.id or history.chat_id
        local previous = id and path and store:getChatById(path, id)
        if previous then title = previous.title or suggestion end
        local data = {
            id = id or store:generateChatId(),
            title = title or suggestion or "Conversation",
            document_path = path,
            timestamp = os.time(),
            messages = history:getMessages(),
            model = history:getModel(),
            metadata = fields,
            book_title = fields.book_title,
            book_author = fields.book_author,
            prompt_action = history.prompt_action,
            launch_context = fields.launch_context,
            domain = fields.domain,
            tags = previous and previous.tags or {},
            starred = previous and previous.starred,
            original_highlighted_text = fields.original_highlighted_text,
            system_metadata = config and config.system,
            used_cache = history.used_cache,
            cached_progress = history.cached_progress,
            cache_action_id = history.cache_action_id,
            book_text_truncated = history.book_text_truncated,
            book_text_coverage_start = history.book_text_coverage_start,
            book_text_coverage_end = history.book_text_coverage_end,
            unavailable_data = history.unavailable_data,
        }
        if path == "__GENERAL_CHATS__" then return store:saveGeneralChat(data) end
        if path == "__MULTI_BOOK_CHATS__" then return store:saveMultiBookChat(data) end
        return store:saveChatToDocSettings(ui, data)
    end

    return function(path, config, suggestion, title)
        local id = persist(path, config, suggestion, title)
        if id then
            history.chat_id = history.chat_id or id
            history.saved_document_path = path
            if config and config.features then config.features.chat_saved = true end
        end
        return id
    end
end
