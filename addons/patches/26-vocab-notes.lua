local DataStorage = require("datastorage")
local Event = require("ui/event")
local Utf8Proc = require("ffi/utf8proc")
local ReaderUI = require("apps/reader/readerui")
local SQ3 = require("lua-ljsqlite3/init")
local JSON = require("json")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")

local db_location = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"

local modules = DataStorage:getDataDir() .. "/patches/kindlehf/vocabulary/"
local SQLite = dofile(modules .. "sqlite.lua")
local runStatement = SQLite.runStatement
local Card = dofile(modules .. "card.lua")
local nonblank = Card.nonblank

local function warnClose(err)
    logger.warn("Vocab notes: failed to close database", err)
end

local function withDatabase(mode, action)
    return SQLite.withConnection(SQ3.open, db_location, mode, action, warnClose)
end

local function foldWord(word)
    if word:find("%z") then return end
    if not word:find("[\128-\255]") then return word:lower() end
    if util.fixUtf8(word, "") == word then return Utf8Proc.lowercase(word) end
end

local function readSource(encoded)
    if not nonblank(encoded) then return end
    local ok, source = pcall(JSON.decode, encoded)
    if not ok or type(source) ~= "table" then return end
    return Card.validateSource(source)
end

local storage = modules .. "storage/"
local Reads = dofile(storage .. "card-reads.lua")(runStatement, withDatabase, nonblank, readSource, foldWord)
local Definition = dofile(storage .. "definition.lua")
local saveDefinition = dofile(storage .. "save-definition.lua")(
    Card, Definition, Reads, readSource, runStatement, withDatabase, function() return os.time() end)
local Source = dofile(storage .. "source.lua")(lfs, function(path) return util.partialMD5(path) end,
    JSON.encode, readSource, function()
        return G_reader_settings:readSetting("vocabulary_builder", {}).with_context ~= false
    end)

local initReader = ReaderUI.init
function ReaderUI:init(...)
    -- The file at this path can change while the engine still holds the old book.
    local path = self.document and self.document.file
    if path and lfs.attributes(path, "mode") == "file" then
        self._vocab_open_fingerprint = util.partialMD5(path)
    end
    return initReader(self, ...)
end

package.loaded.vocab_notes = {
    addWord = saveDefinition,
    saveDefinition = saveDefinition,
    getCard = Reads.getCard,
    getCards = Reads.getCards,
    getCardById = Reads.getCardById,
    hasWord = Reads.hasWord,
    openCard = function(word, ui, parent)
        if ui then return ui:handleEvent(Event:new("OpenVocabularyCard", word, parent)) end
    end,
    getDefinition = function(word)
        local card = Reads.getCard(word)
        return card and card.note or nil
    end,
    getBookTitle = Source.getBookTitle,
    capture = Source.capture,
    decodeSource = function(card) return readSource(card.source) end,
    completeCardCondition = Reads.completeCardCondition,
    resolveSource = Source.resolveSource,
}
