require("setupkoenv")
local ffi = require("ffi")
local mupdf = require("ffi/mupdf")
local note = dofile("patches/kindlehf/pdf/note-contents.lua")
local W = ffi.loadlib("wrap-mupdf")

assert(ffi.arch == "arm" and ffi.abi("hardfp"))
assert(ffi.sizeof("kindlehf_note_target") == 16 and ffi.offsetof("kindlehf_note_target", "quads") == 12)

local pdf, phase, action, lifetime = unpack(arg)
local document = mupdf.openDocument(pdf)
local placements, held = {}, {}
for index, number in ipairs({1, 3, 4}) do
    local page = document:openPage(number)
    local annot = W.mupdf_pdf_first_annot(page.ctx, ffi.cast("pdf_page*", page.page))
    local count = W.mupdf_pdf_annot_quad_point_count(page.ctx, annot)
    local quads = ffi.new("fz_quad[?]", count)
    for i = 0, count - 1 do
        assert(W.mupdf_pdf_annot_quad_point(page.ctx, annot, i, quads + i) ~= nil)
    end
    placements[index] = { page = number, type = ffi.C.PDF_ANNOT_HIGHLIGHT, count = count, quads = quads }
    if lifetime == "held" then
        held[index] = page
    else
        page:close()
    end
end

local function rejectInvalidPlacement()
    local ok, problem = note.write(document, placements, "Invalid placement",
        function() error("Invalid placement reached the write phase") end)
    assert(ok == nil and problem:find("locate", 1, true), problem)
end
placements[3].type = ffi.C.PDF_ANNOT_UNDERLINE
rejectInvalidPlacement()
placements[3].type = ffi.C.PDF_ANNOT_HIGHLIGHT
placements[2].page = 1
rejectInvalidPlacement()
placements[2].page = 3

local function write(fault)
    local writes = 0
    local ok, problem, restored = note.write(document, placements, "Новое • 测试", function(update, index, text)
        writes = writes + 1
        if index == 2 and fault == "before" then error("fault-before") end
        update(index, text)
        collectgarbage()
        if index == 2 and fault == "after" then error("fault-after") end
    end)
    if fault then
        assert(writes == 2 and not ok and restored and problem:find("fault-" .. fault, 1, true), problem)
    else
        assert(writes == 3 and ok, problem)
    end
end
write(phase)
if action == "retry" then write() end
for _, page in ipairs(held) do page:close() end
document:writeDocument(pdf)
document:close()
local reopened = mupdf.openDocument(pdf)
assert(reopened:getPages() == 4)
reopened:close()
print("KINDLEHF_NATIVE_PDF_OK", ffi.arch, jit.status())
