local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local logger = require("logger")

local Write = require("koassistant.storage.history.writes")
local dedicated = require("koassistant.storage.history.dedicated")

local ChatHistoryManager = {}

-- Constants
ChatHistoryManager.CHAT_DIR = DataStorage:getDataDir() .. "/koassistant_chats"
ChatHistoryManager.GENERAL_CHAT_FILE = DataStorage:getSettingsDir() .. "/koassistant_general_chats.lua"
ChatHistoryManager.MULTI_BOOK_CHAT_FILE = DataStorage:getSettingsDir() .. "/koassistant_multi_book_chats.lua"

function ChatHistoryManager.getDocumentSettings(document_path, ui)
    if ui and ui.document and ui.document.file == document_path and ui.doc_settings then
        return ui.doc_settings
    end
    local ReaderUI = package.loaded["apps/reader/readerui"]
    local reader = ReaderUI and ReaderUI.instance
    if reader and reader.document and reader.document.file == document_path and reader.doc_settings then
        -- A second DocSettings instance would be overwritten by the next Reader flush.
        return reader.doc_settings
    end
    return require("docsettings"):open(document_path)
end

function ChatHistoryManager:new()
    local manager = {}
    setmetatable(manager, self)
    self.__index = self

    -- Ensure chat directory exists
    self:ensureChatDirectory()

    return manager
end

-- Check if we should use new storage (v3) or legacy storage (v1)
function ChatHistoryManager:useDocSettingsStorage()
    -- G_reader_settings is a global in KOReader
    local version = G_reader_settings:readSetting("chat_storage_version", 1)
    return version >= 2  -- Both v2 and v3 use similar methods, just different file
end

local function readerSettings()
    return G_reader_settings
end

local function readChats(path)
    return LuaSettings:open(path):readSetting("chats", {})
end

local General = dedicated(readChats, Write.chats, logger,
    "GENERAL_CHAT_FILE", "__GENERAL_CHATS__", "General", "general")
ChatHistoryManager.saveGeneralChat = General.save
ChatHistoryManager.getGeneralChats = General.list
ChatHistoryManager.getGeneralChatById = General.find
ChatHistoryManager.deleteGeneralChat = General.delete
ChatHistoryManager.updateGeneralChat = General.update

local Multi = dedicated(readChats, Write.chats, logger,
    "MULTI_BOOK_CHAT_FILE", "__MULTI_BOOK_CHATS__", "MultiBook", "multi-book")
ChatHistoryManager.saveMultiBookChat = Multi.save
ChatHistoryManager.getMultiBookChats = Multi.list
ChatHistoryManager.getMultiBookChatById = Multi.find
ChatHistoryManager.deleteMultiBookChat = Multi.delete
ChatHistoryManager.updateMultiBookChat = Multi.update

local LegacyPaths = require("koassistant.storage.history.legacy_paths")
ChatHistoryManager.ensureChatDirectory = LegacyPaths.ensureChatDirectory
ChatHistoryManager.hasV1Chats = LegacyPaths.hasV1Chats
ChatHistoryManager.getDocumentHash = LegacyPaths.getDocumentHash
ChatHistoryManager.getDocumentPathFromHash = LegacyPaths.getDocumentPathFromHash
ChatHistoryManager.getDocumentChatDir = LegacyPaths.getDocumentChatDir
ChatHistoryManager.generateChatId = LegacyPaths.generateChatId

local LegacyReads = require("koassistant.storage.history.legacy_reads")
ChatHistoryManager.getAllDocuments = LegacyReads.getAllDocuments
ChatHistoryManager.getChatsForDocument = LegacyReads.getChatsForDocument
ChatHistoryManager.loadChat = LegacyReads.loadChat
ChatHistoryManager.getChatById = LegacyReads.getChatById

local LegacyWrites = require("koassistant.storage.history.legacy_writes")
ChatHistoryManager.saveChat = LegacyWrites.saveChat
ChatHistoryManager.deleteChat = LegacyWrites.deleteChat
ChatHistoryManager.renameChat = LegacyWrites.renameChat
ChatHistoryManager.updateChatData = LegacyWrites.updateChatData

local ExportChat = require("koassistant.storage.history.export")
ChatHistoryManager.exportChatAsText = ExportChat.exportChatAsText
ChatHistoryManager.exportChatAsMarkdown = ExportChat.exportChatAsMarkdown
ChatHistoryManager.exportChat = ExportChat.exportChat

local LastOpened = require("koassistant.storage.history.last_opened")
ChatHistoryManager.setLastOpenedChat = LastOpened.setLastOpenedChat
ChatHistoryManager.getLastOpenedChat = LastOpened.getLastOpenedChat

local scan = require("koassistant.storage.history.scan")
local Queries = require("koassistant.storage.history.queries")(scan, logger)
ChatHistoryManager.getMostRecentChat = Queries.getMostRecentChat
ChatHistoryManager.getChatsByDomain = Queries.getChatsByDomain
ChatHistoryManager.getDomainChatCounts = Queries.getDomainChatCounts
ChatHistoryManager.getAllTags = Queries.getAllTags
ChatHistoryManager.getChatsByTag = Queries.getChatsByTag
ChatHistoryManager.getTagChatCounts = Queries.getTagChatCounts
ChatHistoryManager.getStarredChats = Queries.getStarredChats
ChatHistoryManager.getStarredChatCount = Queries.getStarredChatCount

local Labels = require("koassistant.storage.history.labels")
ChatHistoryManager.addTagToChat = Labels.addTagToChat
ChatHistoryManager.removeTagFromChat = Labels.removeTagFromChat
ChatHistoryManager.starChat = Labels.starChat
ChatHistoryManager.unstarChat = Labels.unstarChat

local DocumentReads = require("koassistant.storage.history.document_reads")
ChatHistoryManager.getChatsFromDocSettings = DocumentReads.getChatsFromDocSettings
ChatHistoryManager.getChatByIdFromDocSettings = DocumentReads.getChatByIdFromDocSettings

local DocumentWrites = require("koassistant.storage.history.document_writes")
ChatHistoryManager.saveChatToDocSettings = DocumentWrites.saveChatToDocSettings
ChatHistoryManager.deleteChatFromDocSettings = DocumentWrites.deleteChatFromDocSettings
ChatHistoryManager.updateChatInDocSettings = DocumentWrites.updateChatInDocSettings

local Index = require("koassistant.storage.history.index")(readerSettings)
ChatHistoryManager.updateChatIndex = Index.updateChatIndex
ChatHistoryManager.getChatIndex = Index.getChatIndex
ChatHistoryManager.validateChatIndex = Index.validateChatIndex

local Rebuild = require("koassistant.storage.history.rebuild")(readerSettings)
ChatHistoryManager.rebuildChatIndex = Rebuild.rebuildChatIndex
ChatHistoryManager._scanDirModeSdr = Rebuild._scanDirModeSdr
ChatHistoryManager._scanHashModeSdr = Rebuild._scanHashModeSdr

local Unified = require("koassistant.storage.history.unified")
ChatHistoryManager.getAllDocumentsUnified = Unified.getAllDocumentsUnified
ChatHistoryManager.getChatsUnified = Unified.getChatsUnified

require("koassistant_history_batches")(ChatHistoryManager, Write.metadata,
    Write.chats, Write.copy, readerSettings)

return ChatHistoryManager
