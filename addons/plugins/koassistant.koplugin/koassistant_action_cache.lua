--[[--
Action Cache module for KOAssistant - Per-book response caching for X-Ray/Recap

Enables incremental updates: when user runs X-Ray at 30%, then again at 50%,
the second request sends only the new content (30%-50%) plus the cached response.

Cache is stored in sidecar directory (auto-moves with books).
Caches results regardless of text extraction. Tracks used_book_text metadata
for dynamic permission gating (caches built without text don't require
text extraction permission to read).

@module koassistant_action_cache
]]

local _ = require("koassistant_gettext")

local ActionCache = {}

-- Cache format version (increment if structure changes)
-- v2: Added used_annotations and used_book_text fields to track permission state when cache was built
local CACHE_VERSION = 2

-- Artifact keys tracked in the browsing index
local ARTIFACT_KEYS = { "_xray_cache", "_summary_cache", "_analyze_cache", "recap", "xray_simple", "book_info", "analyze_highlights", "key_arguments", "discussion_questions", "generate_quiz", "extract_insights" }

-- Reserved keys for document caches (prefixed with _ to avoid collision with action IDs)
ActionCache.XRAY_CACHE_KEY = "_xray_cache"
ActionCache.ANALYZE_CACHE_KEY = "_analyze_cache"
ActionCache.SUMMARY_CACHE_KEY = "_summary_cache"
ActionCache.ARTIFACT_KEYS = ARTIFACT_KEYS

-- Human-readable names for artifact keys
local ARTIFACT_NAMES = {
    ["_xray_cache"] = "X-Ray",
    ["_summary_cache"] = _("Summary"),
    ["_analyze_cache"] = _("Analysis"),
    ["recap"] = _("Recap"),
    ["xray_simple"] = _("X-Ray (Simple)"),
    ["book_info"] = _("About"),
    ["analyze_highlights"] = _("Notes Analysis"),
    ["key_arguments"] = _("Key Arguments"),
    ["discussion_questions"] = _("Discussion Questions"),
    ["generate_quiz"] = _("Generate Quiz"),
    ["extract_insights"] = _("Key Insights"),
}
ActionCache.ARTIFACT_NAMES = ARTIFACT_NAMES

-- Section X-Ray prefix for per-section X-Ray entries (stored in same cache file)
ActionCache.SECTION_XRAY_PREFIX = "_xray_section:"

-- Section prefixes for all section-capable action types
-- Maps action_id (or document cache type) to its section prefix
ActionCache.SECTION_PREFIXES = {
    xray = "_xray_section:",
    summary = "_summary_section:",
    analyze = "_analyze_section:",
    key_arguments = "key_arguments_section:",
    discussion_questions = "discussion_questions_section:",
    generate_quiz = "generate_quiz_section:",
    extract_insights = "extract_insights_section:",
}

-- Human-readable names for section group display (plural for group titles)
ActionCache.SECTION_GROUP_NAMES = {
    xray = _("View Section X-Rays"),
    summary = _("View Section Summaries"),
    analyze = _("View Section Analyses"),
    key_arguments = _("View Section Key Arguments"),
    discussion_questions = _("View Section Discussion Questions"),
    generate_quiz = _("View Section Quizzes"),
    extract_insights = _("View Section Key Insights"),
}

-- Singular type labels for individual section viewer titles
ActionCache.SECTION_TYPE_LABELS = {
    xray = _("X-Ray"),
    summary = _("Summary"),
    analyze = _("Analysis"),
    key_arguments = _("Key Arguments"),
    discussion_questions = _("Discussion Questions"),
    generate_quiz = _("Quiz"),
    extract_insights = _("Key Insights"),
}

-- Wiki entry prefix for per-item encyclopedia entries (stored in same cache file)
ActionCache.WIKI_PREFIX = "_wiki:"

local function readerSettings()
    return G_reader_settings
end

local Sidecars = require("koassistant.storage.cache.sidecars")(readerSettings)
local updateIndex = require("koassistant.storage.cache.index")(
    ActionCache, readerSettings, ARTIFACT_KEYS, CACHE_VERSION)
local store = require("koassistant.storage.cache.repository")(ActionCache, Sidecars, updateIndex)
ActionCache.getPath = store.getPath
ActionCache.clearAll = store.clearAll
ActionCache.hasCacheFile = store.hasCacheFile
ActionCache.refreshIndex = store.refreshIndex

local Entries = require("koassistant.storage.cache.entries")(ActionCache, store, CACHE_VERSION)
ActionCache.get = Entries.get
ActionCache.describeBookSource = Entries.describeBookSource
ActionCache.set = Entries.set
ActionCache.clear = Entries.clear
ActionCache.exists = Entries.exists
ActionCache.clearArtifact = Entries.clearArtifact

local Artifacts = require("koassistant.storage.cache.artifacts")(ActionCache, store, ARTIFACT_KEYS, ARTIFACT_NAMES)
ActionCache.getAvailableArtifacts = Artifacts.getAvailableArtifacts
ActionCache.getAvailableArtifactsWithPinned = Artifacts.getAvailableArtifactsWithPinned

local Documents = require("koassistant.storage.cache.documents")(ActionCache)
ActionCache.getXrayCache = Documents.getXrayCache
ActionCache.setXrayCache = Documents.setXrayCache
ActionCache.getAnalyzeCache = Documents.getAnalyzeCache
ActionCache.setAnalyzeCache = Documents.setAnalyzeCache
ActionCache.getSummaryCache = Documents.getSummaryCache
ActionCache.setSummaryCache = Documents.setSummaryCache
ActionCache.clearXrayCache = Documents.clearXrayCache
ActionCache.clearAnalyzeCache = Documents.clearAnalyzeCache
ActionCache.clearSummaryCache = Documents.clearSummaryCache

local Wiki = require("koassistant.storage.cache.wiki")(ActionCache, store, CACHE_VERSION)
ActionCache.clearWikiEntries = Wiki.clearWikiEntries
ActionCache.getWikiEntry = Wiki.getWikiEntry
ActionCache.setWikiEntry = Wiki.setWikiEntry
ActionCache.clearWikiEntry = Wiki.clearWikiEntry
ActionCache.getWikiEntries = Wiki.getWikiEntries

local Aliases = require("koassistant.storage.cache.aliases")(ActionCache, Sidecars)
ActionCache.getUserAliasesPath = Aliases.getUserAliasesPath
ActionCache.getUserAliases = Aliases.getUserAliases
ActionCache.setUserAliases = Aliases.setUserAliases

local Sections = require("koassistant.storage.cache.sections")(ActionCache, store, CACHE_VERSION)
ActionCache.getSections = Sections.getSections
ActionCache.getSectionCount = Sections.getSectionCount
ActionCache.clearSections = Sections.clearSections
ActionCache.getSectionPrefix = Sections.getSectionPrefix
ActionCache.getSectionGroupName = Sections.getSectionGroupName
ActionCache.getSectionXrays = Sections.getSectionXrays
ActionCache.getSectionXrayCount = Sections.getSectionXrayCount
ActionCache.clearSectionXrays = Sections.clearSectionXrays
ActionCache.hasAnyXray = Sections.hasAnyXray

local Pages = require("koassistant.storage.cache.pages")
ActionCache.reconvertPageSummary = Pages.reconvertPageSummary

local Scope = require("koassistant.storage.cache.scope")(ActionCache, Pages)
ActionCache.findBestXray = Scope.findBestXray
ActionCache.findMatchingSections = Scope.findMatchingSections
ActionCache.findBestSectionForScope = Scope.findBestSectionForScope

local Search = require("koassistant.storage.cache.search")(ActionCache, Pages)
ActionCache.searchAllXrays = Search.searchAllXrays

return ActionCache
