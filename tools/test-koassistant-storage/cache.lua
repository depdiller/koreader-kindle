local ActionCache = require("koassistant_action_cache")
local Export = require("koassistant_export")
local ffi = require("ffi")

local context = ...
local attributes = context.attributes
local book = context.book
local doc_settings = context.doc_settings
local injectFailure = context.injectFailure
local open_file = context.open_file
local read = context.read
local scratch = context.scratch
local staged = context.staged

local response = "\nFirst\n]] ]==] ]==========]\0last\n"
assert(ActionCache.set(book, "recap", response))
assert(ActionCache.get(book, "recap").result == response)
local cache_file = ActionCache.getPath(book)
local cache_before = read(cache_file)
local load_file = dofile
local cache_reads = 0
dofile = function(path)
    if path == cache_file then cache_reads = cache_reads + 1 end
    return load_file(path)
end
local artifacts = ActionCache.getAvailableArtifacts(book)
dofile = load_file
assert(#artifacts == 1 and artifacts[1].key == "recap" and cache_reads == 1)
injectFailure(staged(cache_file), "write")
assert(not ActionCache.set(book, "xray_simple", "Second"))
io.open = open_file
assert(read(cache_file) == cache_before and not attributes(cache_file .. ".koassistant-tmp"))
assert(G_reader_settings.data.koassistant_artifact_index[book].count == 1)

assert(ActionCache.setXrayCache(book, "Main X-Ray"))
assert(ActionCache.set(book, "xray", "Action X-Ray"))
assert(ActionCache.setWikiEntry(book, "characters", "Dara", "Wiki for Dara"))
cache_before = read(cache_file)
injectFailure(staged(cache_file), "close")
assert(not ActionCache.clearArtifact(book, ActionCache.XRAY_CACHE_KEY))
io.open = open_file
assert(read(cache_file) == cache_before)
assert(ActionCache.clearArtifact(book, ActionCache.XRAY_CACHE_KEY))
assert(not ActionCache.getXrayCache(book) and not ActionCache.get(book, "xray"))
assert(#ActionCache.getWikiEntries(book) == 0 and ActionCache.get(book, "recap"))

G_reader_settings:saveSetting("document_metadata_folder", "dir")
assert(ActionCache.hasCacheFile(book)) -- Still at the previous metadata location.
local remove_file = os.remove
os.remove = function(path)
    if path == cache_file then return nil, "read-only sidecar", 13 end
    return remove_file(path)
end
assert(not ActionCache.clearAll(book))
assert(G_reader_settings.data.koassistant_artifact_index[book].count == 1)
os.remove = remove_file
assert(ActionCache.clearAll(book) and not ActionCache.hasCacheFile(book))
assert(not G_reader_settings.data.koassistant_artifact_index[book])

assert(ActionCache.setUserAliases(book, { term = { add = { "alias" } } }))
local alias_file = ActionCache.getUserAliasesPath(book)
injectFailure(staged(alias_file), "close")
assert(not ActionCache.setUserAliases(book, { term = { add = { "new alias" } } }))
io.open = open_file
assert(ActionCache.getUserAliases(book).term.add[1] == "alias")

local export = scratch .. "/chat.txt"
assert(Export.saveToFile("Prior export", export))
injectFailure(staged(export), "close")
assert(not Export.saveToFile("Replacement", export))
io.open = open_file
assert(read(export) == "Prior export" and not attributes(export .. ".koassistant-tmp"))
local Pinned = require("koassistant_pinned_manager")
local conflicting_delimiters = "\n"
for width = 2, 10 do conflicting_delimiters = conflicting_delimiters .. "]" .. string.rep("=", width) .. "]" end
assert(Pinned.addPin(Pinned.GENERAL_KEY, { id = "first", result = conflicting_delimiters }))
local pinned = Pinned.GENERAL_PINNED_FILE
local pinned_before = read(pinned)
injectFailure(staged(pinned), "write")
assert(not Pinned.addPin(Pinned.GENERAL_KEY, { id = "second", result = "New pin" }))
io.open = open_file
assert(Pinned.getGeneralPinned()[1].result == conflicting_delimiters and read(pinned) == pinned_before)

local Notebook = require("koassistant_notebook")
G_reader_settings:saveSetting("document_metadata_folder", "doc")
assert(Notebook.create(book))
local notebook = Notebook.getPath(book)
assert(Notebook.append(notebook, "Entry"))
local notebook_before = read(notebook)
local vault = scratch .. "/koassistant_notebooks"
assert(ffi.C.mkdir(vault, 448) == 0)
local target = vault .. "/" .. Notebook.generateFilename(book)
local features = { notebook_save_location = "central" }
G_reader_settings:saveSetting("features", features)
G_reader_settings:saveSetting("koassistant_notebook_index", { [book] = { size = #notebook_before } })
injectFailure(staged(target), "close")
local moved, failed = Notebook.migrateAll("sidecar", "central", features)
io.open = open_file
assert(moved == 0 and failed == 1 and not attributes(target) and read(notebook) == notebook_before)
assert(Notebook.getPath(book) == notebook and Notebook.getStats(book).migration_source == notebook)
moved, failed = Notebook.migrateAll("central", "central", features)
assert(moved == 1 and failed == 0 and not attributes(notebook))
assert(read(Notebook.getPath(book)):find(notebook_before, 1, true))
assert(doc_settings.data.koassistant_notebook_ref.filename == Notebook.getStats(book).filename)

return notebook_before, features
