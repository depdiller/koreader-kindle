return function(scan, logger)
    local Queries = {}

    local function hasMessages(chat)
        return chat.messages and #chat.messages > 0
    end

    local function newestFirst(a, b)
        return (a.chat.timestamp or 0) > (b.chat.timestamp or 0)
    end

    local function matching(manager, matches)
        local result = {}
        scan(manager, function(chat, path)
            if matches(chat) then
                table.insert(result, { chat = chat, document_path = path })
            end
        end)
        table.sort(result, newestFirst)
        return result
    end

    function Queries:getMostRecentChat()
        local most_recent_chat = nil
        local most_recent_timestamp = 0
        local most_recent_doc_path = nil
        scan(self, function(chat, path)
            if chat.timestamp and chat.timestamp > 0 and hasMessages(chat)
                    and chat.timestamp > most_recent_timestamp then
                most_recent_chat = chat
                most_recent_timestamp = chat.timestamp
                most_recent_doc_path = path
            end
        end)
        if most_recent_chat and most_recent_doc_path then
            logger.info("Found most recent chat: " .. (most_recent_chat.title or "Untitled") ..
                       " with timestamp: " .. most_recent_timestamp)
            return most_recent_chat, most_recent_doc_path
        end

        return nil, nil
    end

    function Queries:getChatsByDomain()
        local domains = { untagged = {} }
        scan(self, function(chat, path)
            if not hasMessages(chat) then return end
            local key = chat.domain or "untagged"
            domains[key] = domains[key] or {}
            table.insert(domains[key], { chat = chat, document_path = path })
        end)
        for _, chats in pairs(domains) do
            table.sort(chats, newestFirst)
        end
        return domains
    end

    -- Get count of chats per domain
    function Queries:getDomainChatCounts()
        local chats_by_domain = self:getChatsByDomain()
        local counts = {}

        for domain_key, chats in pairs(chats_by_domain) do
            counts[domain_key] = #chats
        end

        return counts
    end

    -- Include tags on empty chats in the vocabulary, but not in results or counts.
    function Queries:getAllTags()
        local seen = {}
        scan(self, function(chat)
            if chat.tags then
                for _, tag in ipairs(chat.tags) do seen[tag] = true end
            end
        end)
        local tags = {}
        for tag in pairs(seen) do table.insert(tags, tag) end
        table.sort(tags)
        return tags
    end

    function Queries:getChatsByTag(tag)
        if not tag then return {} end
        return matching(self, function(chat)
            if not chat.tags or not hasMessages(chat) then return false end
            for _, name in ipairs(chat.tags) do
                if name == tag then return true end
            end
            return false
        end)
    end

    function Queries:getTagChatCounts()
        local counts = {}
        scan(self, function(chat)
            if chat.tags and hasMessages(chat) then
                for _, tag in ipairs(chat.tags) do
                    counts[tag] = (counts[tag] or 0) + 1
                end
            end
        end)
        return counts
    end

    local function starred(chat)
        return chat.starred and hasMessages(chat)
    end

    function Queries:getStarredChats()
        return matching(self, starred)
    end

    function Queries:getStarredChatCount()
        local count = 0
        scan(self, function(chat)
            if starred(chat) then count = count + 1 end
        end)
        return count
    end

    return Queries
end
