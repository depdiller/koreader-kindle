local DocSettings = require("docsettings")
local logger = require("logger")

local Index = {}

--- Get book title and author from DocSettings metadata
--- @param doc_path string The document file path
--- @return string title The book title
--- @return string|nil author The book author, or nil
local function getBookMetadata(doc_path)
    local doc_settings = DocSettings:open(doc_path)
    local doc_props = doc_settings:readSetting("doc_props")
    local title = doc_props and (doc_props.display_title or doc_props.title) or nil
    if not title or title == "" then
        title = doc_path:match("([^/]+)%.[^%.]+$") or doc_path
    end
    local author = doc_props and doc_props.authors or nil
    return title, author
end

function Index.document(path, modified)
    local title, author = getBookMetadata(path)
    return { path = path, title = title, author = author, modified = modified or 0 }
end

-- Keep the source index and its persisted copy in sync when a file disappeared.
function Index.scan(settings, key, index, label, exists, field)
    local docs = {}
    local dirty = false
    for path, stats in pairs(index) do
        if exists(path) then
            local doc = Index.document(path, stats.modified)
            doc[field] = stats[field] or 0
            table.insert(docs, doc)
        else
            index[path] = nil
            dirty = true
            logger.dbg("KOAssistant " .. label .. ": Cleaning stale index entry:", path)
        end
    end
    if dirty then
        settings:saveSetting(key, index)
        settings:flush()
        logger.info("KOAssistant " .. label .. ": Cleaned up stale index entries")
    end
    table.sort(docs, function(a, b) return a.modified > b.modified end)
    return docs
end

return Index
