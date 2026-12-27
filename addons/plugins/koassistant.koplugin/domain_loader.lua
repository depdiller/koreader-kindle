-- Domain loader for KOAssistant
-- Loads domain definitions from external files
--
-- Sources (in priority order):
--   1. domains/           - User domains (gitignored, can override built-in)
--   2. prompts/domains/   - Built-in domains (tracked in git)
--
-- Domain file format:
--   Filename: domain_id.md or domain_id.txt (filename becomes the domain ID)
--   First line: # Domain Name (optional, becomes display name)
--   Rest of file: Context text sent to AI
--
-- Example file: domains/research.md
--   # Research
--   Focus on critical thinking and evidence-based reasoning...
--
-- If no heading is found, the display name is derived from the filename:
--   islamic_studies.md -> "Islamic Studies"

local lfs = require("libs/libkoreader-lfs")
local DomainText = require("koassistant.editors.domain.text")
local Catalog = require("koassistant.editors.domain.catalog")

local DomainLoader = {}

-- Get the plugin directory path
local function getPluginPath()
    local info = debug.getinfo(1, "S")
    local path = info.source:match("@(.*/)")
    return path or "./"
end

-- Read file contents
local function readFile(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local content = file:read("*a")
    file:close()
    return content
end

-- Load domains from a specific folder path
-- @param folder_path: Full path to the folder
-- @param source: Source identifier ("builtin" or "folder")
-- @return table: domain_id -> { name, context, external, source }
local function loadFromFolder(folder_path, source)
    local domains = {}

    -- Check if folder exists
    local attr = lfs.attributes(folder_path)
    if not attr or attr.mode ~= "directory" then
        return domains
    end

    -- Iterate through files in the folder
    for file in lfs.dir(folder_path) do
        -- Only process .md and .txt files, skip README files
        local lower_file = file:lower()
        if (file:match("%.md$") or file:match("%.txt$")) and not lower_file:match("^readme%.") then
            local id = file:gsub("%.md$", ""):gsub("%.txt$", "")
            local content = readFile(folder_path .. file)

            if content then
                local domain = DomainText.parse(content, id, source)

                if domain then
                    domains[id] = domain
                end
            end
        end
    end

    return domains
end

-- Load all domains from user folder only (for backward compatibility)
-- Returns: table of domain_id -> { name, context, external, source }
function DomainLoader.load()
    local domains_path = getPluginPath() .. "domains/"
    return loadFromFolder(domains_path, "folder")
end

-- Load built-in domains from prompts/domains/
-- Returns: table of domain_id -> { name, context, external, source }
function DomainLoader.loadBuiltin()
    local builtin_path = getPluginPath() .. "prompts/domains/"
    return loadFromFolder(builtin_path, "builtin")
end

-- Load all domains from all sources
-- User domains override built-in domains with same ID
-- Returns: table of domain_id -> { name, context, external, source }
function DomainLoader.loadAll()
    local all_domains = {}

    -- Load built-in first (lower priority)
    local builtin = DomainLoader.loadBuiltin()
    for id, domain in pairs(builtin) do
        all_domains[id] = domain
    end

    -- Load user domains (higher priority, overrides built-in)
    local user = DomainLoader.load()
    for id, domain in pairs(user) do
        all_domains[id] = domain
    end

    return all_domains
end

-- Get sorted list of domain IDs for UI
-- Sorts alphabetically by display name
function DomainLoader.getSortedIds(domains)
    local ids = {}
    for id in pairs(domains) do
        table.insert(ids, id)
    end
    table.sort(ids, function(a, b)
        return (domains[a].name or a) < (domains[b].name or b)
    end)
    return ids
end

-- Get a single domain by ID
function DomainLoader.get(domains, id)
    return domains[id]
end

-- Check if any domains are available
function DomainLoader.hasAny(domains)
    return next(domains) ~= nil
end

-- Get the user domains folder path (for UI display)
function DomainLoader.getFolderPath()
    return getPluginPath() .. "domains/"
end

-- Get the built-in domains folder path
function DomainLoader.getBuiltinPath()
    return getPluginPath() .. "prompts/domains/"
end

-- Get all domains from all sources: builtin, folder, and UI-created
-- @param custom_domains: Array of UI-created domains from settings (optional)
-- @return table: { id = { id, name, context, source, display_name } }
function DomainLoader.getAllDomains(custom_domains)
    return Catalog.collect(DomainLoader.loadAll(), custom_domains)
end

-- Get sorted list of domain entries for UI display
-- @param custom_domains: Array of UI-created domains from settings (optional)
-- @return table: Array of domain entries sorted by display_name
function DomainLoader.getSortedDomains(custom_domains)
    return Catalog.sorted(DomainLoader.getAllDomains(custom_domains))
end

-- Get a specific domain by ID
-- @param id: Domain ID to look up
-- @param custom_domains: Array of UI-created domains from settings (optional)
-- @return table or nil: Domain entry or nil if not found
function DomainLoader.getDomainById(id, custom_domains)
    if not id then return nil end
    return Catalog.find(id, DomainLoader.loadAll(), custom_domains)
end

return DomainLoader
