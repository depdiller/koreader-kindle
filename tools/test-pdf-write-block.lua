-- Exercise the installed PDF adapter and transaction with deterministic native outcomes.
local root = assert(arg[1])
local ffi = require("ffi")
ffi.cdef[[
typedef struct { float x, y; } point;
typedef struct { point ul, ur, ll, lr; } fz_quad;
typedef struct fz_context fz_context;
typedef struct fz_document fz_document;
]]
local events, restore, commit = {}, 0, 0
local function record(event) events[#events + 1] = event end
local api = {
    kindlehf_note_begin_v1 = function() record("begin") return {} end,
    kindlehf_note_update_v1 = function() record("update") return 1 end,
    kindlehf_note_commit_v1 = function() record("commit") return commit end,
    kindlehf_note_restore_v1 = function() record("restore") return restore end,
    kindlehf_note_drop_v1 = function() record("drop") end,
}
ffi.loadlib = function(name) assert(name == "wrap-mupdf") return api end
package.loaded["ffi/mupdf_h"] = true
local Pdf = {}
local file = assert(io.open(root .. "/frontend/document/pdfdocument.lua"))
local code = file:read("*a")
file:close()
local methods = assert(code:match("(function PdfDocument:_checkIfWritable.-)function PdfDocument:getLinkFromPosition"))
local env = setmetatable({
    PdfDocument = Pdf, ffi = ffi, C = { PDF_ANNOT_HIGHLIGHT = 8 },
    util = { getFileNameSuffix = function() return "pdf" end },
    DataStorage = { getDataDir = function() return root end },
    logger = { err = function() end, info = function() end },
    Document = { close = function() record("close") end },
    require = function(name)
        assert(name == "document/documentregistry")
        return { getReferenceCount = function() return 1 end }
    end,
}, { __index = _G })
setfenv(assert(loadstring(methods)), env)()
local function open()
    return setmetatable({
        file = "test.pdf", is_writable = true, is_edited = true,
        resetTileCacheValidity = function() record("refresh") end,
        _document = { ctx = {}, doc = {}, writeDocument = function() record("persist") end,
            openPage = function() error("Mutated a blocked PDF") end },
    }, { __index = Pdf })
end
local targets = { { page = 1, pboxes = { { x = 1, y = 2, w = 3, h = 4 } } } }
targets[2] = { page = 2, pboxes = { { x = 10, y = 12, w = 3, h = 4 } } }
local function save(doc) doc:updateHighlightContentsBatch(targets, "lighten", "new") end
local function trace(expected)
    local actual = table.concat(events, ",")
    assert(actual == expected, actual)
    events = {}
end

local doc = open()
local ok, err = pcall(save, doc)
assert(not ok and err:find("rollback failed", 1, true))
trace("begin,update,update,refresh,commit,restore,drop")
assert(not pcall(save, doc))
assert(doc:saveHighlight(1, targets[1]) == false)
assert(doc:deleteHighlight(1, targets[1]) == false)
assert(doc:updateHighlightContents(1, targets[1], "again") == false)
doc:writeDocument()
doc:close()
trace("close")
assert(doc:_checkIfWritable() == false, "Non-batch writes still allowed after rollback failure")

local reopened = open()
restore = 1
assert(not pcall(save, reopened))
trace("begin,update,update,refresh,commit,restore,drop")
commit = 1
save(reopened)
reopened:close()
trace("begin,update,update,refresh,commit,drop,persist,close")
-- Cache errors occur after the final placement, while native rollback is legal.
local function cacheFailure()
    record("refresh")
    error("cache unavailable", 0)
end
for _, edited in ipairs({false, true}) do
    local pdf = open()
    pdf.is_edited = edited
    local refresh = pdf.resetTileCacheValidity
    pdf.resetTileCacheValidity = cacheFailure
    local saved, problem = pcall(save, pdf)
    assert(not saved and problem == "cache unavailable" and pdf.is_edited == edited)
    trace("begin,update,update,refresh,restore,drop")
    assert(pdf:_checkIfWritable())
    pdf.resetTileCacheValidity = refresh
    save(pdf)
    assert(pdf.is_edited)
    pdf:close()
    trace("begin,update,update,refresh,commit,drop,persist,close")
end

local cancelled = open()
cancelled.is_edited = false
cancelled.resetTileCacheValidity = cacheFailure
assert(not pcall(save, cancelled))
cancelled:close()
trace("begin,update,update,refresh,restore,drop,close")

restore = 0
local blocked = open()
blocked.resetTileCacheValidity = cacheFailure
assert(not pcall(save, blocked) and not blocked:_checkIfWritable())
blocked:close()
trace("begin,update,update,refresh,restore,drop,close")
print("PDF rollback, cache failure, write lock, reopen and retry passed")
