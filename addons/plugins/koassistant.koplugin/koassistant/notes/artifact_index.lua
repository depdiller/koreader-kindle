local ActionCache = require("koassistant_action_cache")
local PinnedManager = require("koassistant_pinned_manager")
local logger = require("logger")
local Index = require("koassistant.notes.document_index")

local Artifacts = {}

local function cached(lfs, path)
    local cache = ActionCache.getPath(path)
    return cache and lfs.attributes(cache, "mode") == "file"
end

local function mergePinned(docs, pinned_index)
    -- Merge per-book pinned counts into docs, and add docs that only have pinned (no cache)
    local docs_by_path = {}
    for _idx, doc in ipairs(docs) do
        docs_by_path[doc.path] = doc
    end
    for doc_path, pstats in pairs(pinned_index) do
        if doc_path ~= PinnedManager.GENERAL_KEY and doc_path ~= PinnedManager.MULTI_BOOK_KEY then
            local existing = docs_by_path[doc_path]
            if existing then
                existing.pinned_count = pstats.count
                -- Use newer timestamp between cache and pinned
                if (pstats.modified or 0) > (existing.modified or 0) then
                    existing.modified = pstats.modified
                end
            else
                -- Book only has pinned artifacts (no cache)
                local doc = Index.document(doc_path, pstats.modified)
                doc.count = 0
                doc.pinned_count = pstats.count
                table.insert(docs, doc)
            end
        end
    end

    -- Re-sort after merge (pinned-only docs may be newer)
    table.sort(docs, function(a, b) return a.modified > b.modified end)
end

function Artifacts.read(browser, settings)
    local lfs = require("libs/libkoreader-lfs")
    -- One-time migration: scan known document paths for existing cache files
    local migration_version = settings:readSetting("koassistant_artifact_index_version")
    if not migration_version or migration_version < 1 then
        browser:migrateExistingArtifacts()
        settings:saveSetting("koassistant_artifact_index_version", 1)
        settings:flush()
    end

    local index = settings:readSetting("koassistant_artifact_index", {})
    local docs = Index.scan(settings, "koassistant_artifact_index", index, "Artifacts", function(path)
        return cached(lfs, path)
    end, "count")
    local pins = PinnedManager.getPinnedIndex()
    mergePinned(docs, pins)
    return docs, pins
end

--- One-time migration: scan known document paths for existing cache files.
--- Checks ReadHistory, chat index, and notebook index for known document paths,
--- then refreshes the artifact index for any that have cache files.
function Artifacts.migrate(settings)
    logger.info("KOAssistant Artifacts: Running one-time migration for existing artifacts")
    local lfs = require("libs/libkoreader-lfs")

    -- Collect unique document paths from all known sources
    local doc_paths = {}

    -- Source 1: KOReader reading history (most complete — all books ever opened)
    local ok, ReadHistory = pcall(require, "readhistory")
    if ok and ReadHistory and ReadHistory.hist then
        for _idx, item in ipairs(ReadHistory.hist) do
            if item.file then
                doc_paths[item.file] = true
            end
        end
    end

    -- Source 2: Chat index
    local chat_index = settings:readSetting("koassistant_chat_index", {})
    for doc_path, _val in pairs(chat_index) do
        if doc_path ~= "__GENERAL_CHATS__" and doc_path ~= "__MULTI_BOOK_CHATS__" then
            doc_paths[doc_path] = true
        end
    end

    -- Source 3: Notebook index
    local notebook_index = settings:readSetting("koassistant_notebook_index", {})
    for doc_path, _val in pairs(notebook_index) do
        doc_paths[doc_path] = true
    end

    -- Check each path for a cache file and refresh
    local found = 0
    for doc_path, _val in pairs(doc_paths) do
        if cached(lfs, doc_path) then
            ActionCache.refreshIndex(doc_path)
            found = found + 1
        end
    end

    logger.info("KOAssistant Artifacts: Migration complete, scanned", next(doc_paths) and "documents" or "0 documents", ", found", found, "with artifacts")
end

-- The last artifact may have been deleted since the menu was opened.
function Artifacts.forget(settings, doc_path)
    local index = settings:readSetting("koassistant_artifact_index", {})
    index[doc_path] = nil
    settings:saveSetting("koassistant_artifact_index", index)
    settings:flush()
    -- Also clean pinned index if no pinned remain
    local pindex = settings:readSetting("koassistant_pinned_index", {})
    if pindex[doc_path] then
        pindex[doc_path] = nil
        settings:saveSetting("koassistant_pinned_index", pindex)
        settings:flush()
    end
end

return Artifacts
