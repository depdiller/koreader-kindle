-- General and multi-book conversations share the same keyed LuaSettings format.
return function(read, write, logger, file_key, document_path, name, label)
    local function save(manager, data)
        if not data or not data.id then
            logger.warn("save" .. name .. "Chat: Missing chat_data or chat_data.id")
            return false
        end
        local path = manager[file_key]
        local chats = read(path)
        chats[data.id] = data
        local ok, err = write(path, chats)
        if not ok then
            logger.warn("save" .. name .. "Chat: " .. (err or "Write failed"))
            return false
        end
        manager:setLastOpenedChat(document_path, data.id)
        logger.info("Saved " .. label .. " chat: " .. data.id)
        return data.id
    end

    local function list(manager)
        local chats = read(manager[file_key])
        local result = {}
        for _, chat in pairs(chats) do table.insert(result, chat) end
        table.sort(result, function(a, b)
            return (a.timestamp or 0) > (b.timestamp or 0)
        end)
        logger.info("Loaded " .. #result .. " " .. label .. " chats")
        return result
    end

    local function find(manager, id)
        if not id then
            logger.warn("get" .. name .. "ChatById: Missing chat_id")
            return nil
        end
        local chats = read(manager[file_key])
        return chats[id]
    end

    local function edit(manager, id, updates)
        local operation = (updates and "update" or "delete") .. name .. "Chat: "
        local path = manager[file_key]
        local chats = read(path)
        if not chats[id] then
            logger.warn(operation .. "Chat not found: " .. id)
            return false
        end
        if updates then
            for key, value in pairs(updates) do chats[id][key] = value end
        else
            chats[id] = nil
        end
        local ok, err = write(path, chats)
        if not ok then
            logger.warn(operation .. (err or "Write failed"))
            return false
        end
        logger.info((updates and "Updated " or "Deleted ") .. label .. " chat: " .. id)
        return true
    end

    local function delete(manager, id)
        if not id then
            logger.warn("delete" .. name .. "Chat: Missing chat_id")
            return false
        end
        return edit(manager, id)
    end

    local function update(manager, id, updates)
        if not id or not updates then
            logger.warn("update" .. name .. "Chat: Missing chat_id or updates")
            return false
        end
        return edit(manager, id, updates)
    end

    return { save = save, list = list, find = find, delete = delete, update = update }
end
