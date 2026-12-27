local lfs = require("libs/libkoreader-lfs")

local function scanLegacy(manager, visit)
    if not lfs.attributes(manager.CHAT_DIR, "mode") then return end
    for hash in lfs.dir(manager.CHAT_DIR) do
        local dir = manager.CHAT_DIR .. "/" .. hash
        if hash ~= "." and hash ~= ".." and lfs.attributes(dir, "mode") == "directory" then
            for file in lfs.dir(dir) do
                if file:match("%.lua$") then
                    local chat = manager:loadChat(dir .. "/" .. file)
                    if chat then visit(chat, chat.document_path) end
                end
            end
        end
    end
end

-- Preserve encounter order for equal timestamps. The dedicated files contain
-- sorted lists, while the metadata index and document chats are keyed by ID.
return function(manager, visit)
    if not manager:useDocSettingsStorage() then
        return scanLegacy(manager, visit)
    end
    local DocSettings = require("docsettings")
    for _, chat in ipairs(manager:getGeneralChats()) do
        if chat then visit(chat, "__GENERAL_CHATS__") end
    end
    for _, chat in ipairs(manager:getMultiBookChats()) do
        if chat then visit(chat, "__MULTI_BOOK_CHATS__") end
    end
    local index = manager:getChatIndex()
    for path in pairs(index) do
        if path ~= "__GENERAL_CHATS__" and lfs.attributes(path, "mode") then
            local settings = DocSettings:open(path)
            local chats = settings:readSetting("koassistant_chats", {})
            for _, chat in pairs(chats) do
                if chat then visit(chat, path) end
            end
        end
    end
end
