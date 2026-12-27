--- X-Ray JSON parser and renderer
--- Pure data module: no UI dependencies.
--- Handles JSON parsing, markdown rendering, character search, and chapter matching.

local json = require("json")
local Arabic = require("koassistant.reading.parser.arabic")
local Schema = require("koassistant.reading.parser.schema")
local Decode = require("koassistant.reading.parser.decode")
local Spans = require("koassistant.reading.parser.boundaries")
local Occurrences = require("koassistant.reading.parser.occurrences")
local Categories = require("koassistant.reading.parser.categories")
local Relations = require("koassistant.reading.parser.relations")
local Search = require("koassistant.reading.parser.search")
local Merge = require("koassistant.reading.parser.merge")
local Detail = require("koassistant.reading.parser.detail")
local Markdown = require("koassistant.reading.parser.markdown")

local XrayParser = {}

XrayParser.normalizeArabic = Arabic.normalizeArabic
XrayParser.containsArabic = Arabic.containsArabic
XrayParser.buildArabicSearchRegex = Arabic.buildArabicSearchRegex
XrayParser.isFiction = Schema.isFiction
XrayParser.isAcademic = Schema.isAcademic
XrayParser.getCharacterKey = Schema.getCharacterKey
XrayParser.getCharacters = Schema.getCharacters
XrayParser.isJSON = Decode.isJSON
XrayParser._collectMatchSpans = Spans._collectMatchSpans
XrayParser._countOccurrences = Spans._countOccurrences
XrayParser.countItemOccurrences = Occurrences.countItemOccurrences
XrayParser.findCharactersInChapter = Occurrences.findCharactersInChapter
XrayParser.getCategories = Categories.getCategories
XrayParser.getItemName = Categories.getItemName
XrayParser.getItemSecondary = Categories.getItemSecondary
XrayParser.resolveConnection = Relations.resolveConnection
XrayParser.mergeUserAliases = Relations.mergeUserAliases
XrayParser.buildEntityIndex = Relations.buildEntityIndex
XrayParser.searchCharacters = Search.searchCharacters
XrayParser.searchAll = Search.searchAll
XrayParser.merge = Merge.merge
XrayParser.formatItemDetail = Detail.formatItemDetail
XrayParser.renderToMarkdown = Markdown.renderToMarkdown

function XrayParser.parse(text)
    return Decode.parse(text, json.decode)
end

function XrayParser.findItemsInChapter(data, chapter_text)
    if not chapter_text or chapter_text == "" then return {} end
    return Occurrences.findItemsInChapter(Categories.getCategories(data), chapter_text)
end

return XrayParser
