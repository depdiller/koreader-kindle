-- Run from the repository root with luajit tools/test-notes-contract.lua.
local placements = dofile("addons/modules/kindlehf/pdf/note-placements.lua")
local single = { pos0 = { page = 7 }, pos1 = { page = 7 }, pboxes = {} }
assert(#placements(single) == 0)
single.pboxes = { { x = 1 } }
local batch = placements(single)
assert(#batch == 1 and batch[1].page == 7 and batch[1].pboxes == single.pboxes)

-- Load the production hook with just the Reader and document ports it uses.
local highlight = { document = { is_pdf = true }, ui = {}, highlight_write_into_pdf = true }
local function noop() end
local messages, changes = 0, 0
local imports = {
    logger = { info = noop, warn = noop },
    ["apps/reader/modules/readerhighlight"] = highlight,
    datastorage = { getDataDir = function() return "addons" end },
    ["ui/uimanager"] = { show = function() messages = messages + 1 end },
    ["ui/widget/infomessage"] = { new = noop },
    ["ui/event"] = { new = function(_, name) return name end },
    gettext = function(text) return text end,
}
local function loadModule(path)
    if path == "addons/patches/kindlehf/ui/book-note.lua" then return {} end
    assert(path == "addons/patches/kindlehf/pdf/note-placements.lua")
    return placements
end
local hook = assert(loadfile("addons/patches/24-highlight-nav.lua"))
setfenv(hook, setmetatable({
    require = function(name) return imports[name] or {} end,
    dofile = loadModule, package = { loaded = {} },
}, { __index = _G }))()

local item = {
    drawer = "lighten", note = "old", pos0 = { page = 2 }, pos1 = { page = 4 },
    ext = { [2] = { pboxes = { { x = 2 } } }, [3] = { pboxes = {} } },
}
local attempts = 0
function highlight.document:updateHighlightContentsBatch(parts, drawer, text)
    attempts = attempts + 1
    assert(drawer == item.drawer and text == "" and #parts == 2)
    assert(parts[1].page == 2 and parts[1].pboxes == item.ext[2].pboxes)
    assert(parts[2].page == 4 and parts[2].pboxes == item.ext[4].pboxes)
    if attempts == 1 then error("second placement failed") end
    return true
end
highlight.view = { highlight = {} }
function highlight.ui:handleEvent(event)
    assert(event == "AnnotationsModified" and item.note == nil)
    changes = changes + 1
end

-- Missing geometry is a preflight failure, unlike the blank middle page.
local ok, problem = pcall(highlight.writePdfAnnotation, highlight, "content", item, "new")
assert(not ok and problem == "Missing saved PDF note placement geometry on page 4")
assert(attempts == 0 and item.note == "old")
item.ext[4] = { pboxes = { { x = 4 } } }
assert(not highlight:removeBookNoteText(item))
assert(attempts == 1 and messages == 1 and changes == 0 and item.note == "old")
assert(highlight:removeBookNoteText(item))
assert(attempts == 2 and messages == 1 and changes == 1 and item.note == nil)

-- A marker has no physical markup even at the same positions.
item.drawer = "none"
highlight:writePdfAnnotation("content", item, "marker")
assert(attempts == 2)
print("PDF note placement, failure and retry passed")
