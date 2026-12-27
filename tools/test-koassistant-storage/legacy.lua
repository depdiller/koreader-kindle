local Backup = require("koassistant_backup_manager")
local DocSettings = require("docsettings")
local ffi = require("ffi")
local History = require("koassistant_chat_history_manager")
local Notebook = require("koassistant_notebook")

local context = ...
local attributes = context.attributes
local book = context.book
local doc_settings = context.doc_settings
local features = context.features
local notebook_before = context.notebook_before
local read = context.read
local scratch = context.scratch
local writeFixture = context.writeFixture

-- Replacing legacy chats must keep the original directory through copy and rename failures.
local live_legacy = scratch .. "/live-legacy"
assert(ffi.C.mkdir(live_legacy, 448) == 0)
writeFixture(live_legacy .. "/old.lua", "old chat")
local legacy = setmetatable({ CHAT_DIR = live_legacy }, { __index = Backup })
function legacy:_copyDirectory(_, dest)
    assert(ffi.C.mkdir(dest, 448) == 0)
    writeFixture(dest .. "/new.lua", self.fail and "partial" or "new chat")
    if self.fail then return nil, "simulated copy failure" end
    return true
end
legacy.fail = true
assert(not legacy:_restoreLegacyChats("archive", false))
assert(read(live_legacy .. "/old.lua") == "old chat" and not attributes(live_legacy .. ".restore-tmp"))
legacy.fail = false
local rename = os.rename
os.rename = function(source, target)
    if source == live_legacy .. ".restore-tmp" then return nil, "simulated rename failure" end
    return rename(source, target)
end
assert(not legacy:_restoreLegacyChats("archive", false))
os.rename = rename
assert(read(live_legacy .. "/old.lua") == "old chat" and not attributes(live_legacy .. ".restore-previous"))
assert(os.rename(live_legacy, live_legacy .. ".restore-previous"))
local legacy_history = setmetatable({ CHAT_DIR = live_legacy }, { __index = History })
legacy_history:ensureChatDirectory()
assert(read(live_legacy .. "/old.lua") == "old chat")
assert(legacy:_restoreLegacyChats("archive", false))
assert(read(live_legacy .. "/new.lua") == "new chat" and not attributes(live_legacy .. "/old.lua"))

-- Two index entries may adopt the same vault file. Each must get its own sidecar.
local second_book = scratch .. "/other.epub"
local second_directory = scratch .. "/other-sdr"
assert(ffi.C.mkdir(second_directory, 448) == 0)
local second_settings = doc_settings:extend{
    doc_sidecar_dir = second_directory,
    data = { doc_path = second_book },
}
local get_sidecar_dir = DocSettings.getSidecarDir
function DocSettings:getSidecarDir(path, location)
    if path == second_book then return second_directory end
    return get_sidecar_dir(self, path, location)
end
function DocSettings:open(path)
    assert(path == second_book)
    return second_settings
end
local migrated = Notebook.getPath(book)
local entry = G_reader_settings:readSetting("koassistant_notebook_index")[book]
G_reader_settings:saveSetting("koassistant_notebook_index", { [book] = entry, [second_book] = { filename = entry.filename } })
G_reader_settings:saveSetting("features", {})
local moved, failed = Notebook.migrateAll("central", "sidecar", features)
assert(moved == 2 and failed == 0 and not attributes(migrated))
assert(read(Notebook.getPath(book)) == notebook_before and read(Notebook.getPath(second_book)) == notebook_before)
