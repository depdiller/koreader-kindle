-- Run from the repository root with luajit tools/test-notes-contract.lua.
local placements = dofile("addons/modules/kindlehf/pdf/note-placements.lua")
local single = { pos0 = { page = 7 }, pos1 = { page = 7 }, pboxes = {} }
assert(#placements(single) == 0)
single.pboxes = { { x = 1 } }
local batch = placements(single)
assert(#batch == 1 and batch[1].page == 7 and batch[1].pboxes == single.pboxes)

-- Load the production hook with just the Reader and document ports it uses.
local highlight = { document = { is_pdf = true }, ui = {}, highlight_write_into_pdf = true }
local nativeWrites = {}
function highlight:writePdfAnnotation(action, item)
    assert(action == "save")
    nativeWrites[#nativeWrites + 1] = item
    item.pboxes = { { normalized = true } }
    return "native"
end
local function noop() end
local messages, changes = 0, 0
local viewer
local bookNote = { viewer = { new = function(_, opts) return opts end } }
local imports = {
    device = { screen = { scaleBySize = function(_, size) return size end } },
    ["ui/size"] = { padding = { default = 5 } },
    kindle_action_layout = { buttonHeight = function() return 50 end },
    kindle_vocab_passage = { pageFor = noop },
    kindle_dialog_ownership = { show = function(_, opts) viewer = opts end },
    logger = { info = noop, warn = noop },
    ["apps/reader/modules/readerhighlight"] = highlight,
    datastorage = { getDataDir = function() return "addons" end },
    ["ui/uimanager"] = { show = function() messages = messages + 1 end },
    ["ui/widget/infomessage"] = { new = noop },
    ["ui/event"] = { new = function(_, name) return name end },
    gettext = function(text) return text end,
}
local hook = assert(loadfile("addons/patches/24-highlight-nav.lua"))
local loaded = {}
local function loadModule(path)
    if path == "addons/patches/kindlehf/ui/book-note.lua" then return bookNote end
    local module = assert(path:match("^addons/patches/kindlehf/(.*%.lua)$"))
    local chunk = assert(loadfile("addons/modules/kindlehf/" .. module))
    return setfenv(chunk, getfenv(hook))()
end
setfenv(hook, setmetatable({
    require = function(name) return imports[name] or loaded[name] or {} end,
    dofile = loadModule, package = { loaded = loaded },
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

-- Blank pages retain their slot without asking MuPDF to create an empty annotation.
function highlight.document:getTextBoxes(page)
    assert(page == 2 or page == 3)
    if page == 2 then return { { { x0 = 0, y0 = 1, x1 = 2, y1 = 3 } } } end
end
function highlight.document:getTextFromPositions(start, finish)
    assert(start.page == 2 and finish.x == 2)
    return { text = "first", pboxes = item.ext[2].pboxes }
end
local function selected(page)
    return highlight:getExtendedHighlightPage(item.pos0, item.pos1, page)
end
assert(next(selected(1)) == nil and next(selected(5)) == nil)
assert(selected(2).text == "first " and selected(3).text == "" and #selected(3).pboxes == 0)
function highlight:getSavedExtendedHighlightPage(annotation, page)
    assert(annotation == item)
    return { page = page, pboxes = annotation.ext[page].pboxes }
end
highlight:writePdfAnnotation("save", item)
assert(#nativeWrites == 2 and nativeWrites[1].page == 2 and nativeWrites[2].page == 4)
assert(item.ext[2].pboxes[1].normalized and item.ext[4].pboxes[1].normalized and #item.ext[3].pboxes == 0)
assert(highlight:writePdfAnnotation("save", single) == "native" and nativeWrites[3] == single)

-- A marker has no physical markup even at the same positions.
item.drawer = "none"
highlight:writePdfAnnotation("content", item, "marker")
assert(attempts == 2)
-- The annotation array can move while the note editor is open.
highlight.screen_w, highlight.screen_h = 600, 800
for _, removed in ipairs({ false, true }) do
    local callback, deleted
    local marker, neighbor = { drawer = "none", note = "edit" }, { note = "keep" }
    local annotations = { marker }
    highlight.ui.annotation = { annotations = annotations }
    highlight.ui.bookmark = { setBookmarkNote = function(_, i, _, _, fn)
        assert(annotations[i] == marker)
        callback = fn
    end }
    function highlight:deleteHighlight(i) deleted = table.remove(annotations, i) end
    highlight:_showNavigableNote({ 1 }, 1)
    viewer.buttons_table[1][1].callback()
    marker.note = nil
    if removed then table.remove(annotations, 1) end
    table.insert(annotations, 1, neighbor)
    callback()
    assert(annotations[1] == neighbor and #annotations == 1)
    assert((removed and not deleted) or (not removed and deleted == marker))
end
print("PDF note placement, blank pages, failure, retry and marker identity passed")
