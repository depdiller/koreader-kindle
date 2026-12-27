local LuaSettings = require("luasettings")
local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

local Inventory = {}

-- Count items for manifest
function Inventory:_countItems(options)
    local counts = {}

    -- Count domains
    if options.include_content then
        local domains_dir = self.PLUGIN_DIR .. "/domains"
        if lfs.attributes(domains_dir, "mode") == "directory" then
            local count = 0
            for entry in lfs.dir(domains_dir) do
                if entry ~= "." and entry ~= ".." and (entry:match("%.md$") or entry:match("%.txt$")) then
                    count = count + 1
                end
            end
            counts.domains = count
        else
            counts.domains = 0
        end

        -- Count behaviors
        local behaviors_dir = self.PLUGIN_DIR .. "/behaviors"
        if lfs.attributes(behaviors_dir, "mode") == "directory" then
            local count = 0
            for entry in lfs.dir(behaviors_dir) do
                if entry ~= "." and entry ~= ".." and (entry:match("%.md$") or entry:match("%.txt$")) then
                    count = count + 1
                end
            end
            counts.behaviors = count
        else
            counts.behaviors = 0
        end
    end

    -- Count chats
    if options.include_chats then
        local total_chats = 0

        local ChatHistoryManager = require("koassistant_chat_history_manager")
        local chat_manager = ChatHistoryManager:new()

        if chat_manager:useDocSettingsStorage() then
            -- v2: Count from chat index and general chats
            local chat_index = chat_manager:getChatIndex()

            for doc_path, info in pairs(chat_index) do
                total_chats = total_chats + (info.count or 0)
            end

            -- Add general chats
            local general_chats = chat_manager:getGeneralChats()
            total_chats = total_chats + #general_chats

            -- Add multi-book chats
            local multi_book_chats = chat_manager:getMultiBookChats()
            total_chats = total_chats + #multi_book_chats

            logger.dbg("BackupManager: Counted", total_chats, "chats (v2 storage)")
        else
            -- v1: Count from CHAT_DIR directory
            if lfs.attributes(self.CHAT_DIR, "mode") == "directory" then
                for doc_hash in lfs.dir(self.CHAT_DIR) do
                    if doc_hash ~= "." and doc_hash ~= ".." then
                        local doc_dir = self.CHAT_DIR .. "/" .. doc_hash
                        if lfs.attributes(doc_dir, "mode") == "directory" then
                            for entry in lfs.dir(doc_dir) do
                                if entry:match("%.lua$") then
                                    total_chats = total_chats + 1
                                end
                            end
                        end
                    end
                end
            end

            logger.dbg("BackupManager: Counted", total_chats, "chats (v1 storage)")
        end

        counts.chats = total_chats
    end

    -- Count custom providers, models, behaviors from settings
    if options.include_settings then
        local settings = LuaSettings:open(self.SETTINGS_DIR .. "/koassistant_settings.lua")
        local features = settings:readSetting("features") or {}

        counts.custom_providers = 0
        if features.custom_providers then
            counts.custom_providers = #features.custom_providers
        end

        counts.custom_models = 0
        if features.custom_models then
            for provider, models in pairs(features.custom_models) do
                counts.custom_models = counts.custom_models + #models
            end
        end

        counts.custom_behaviors = 0
        if features.custom_behaviors then
            for _, _ in pairs(features.custom_behaviors) do
                counts.custom_behaviors = counts.custom_behaviors + 1
            end
        end
    end

    return counts
end

return Inventory
