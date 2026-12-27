-- Run from the repository root with luajit tools/test-kh1-reading.lua.
local selection = "addons/modules/kindlehf/selection/"
local Placement = dofile(selection .. "placement.lua")
local Lifecycle = dofile(selection .. "lifecycle.lua")
local Session = dofile(selection .. "session.lua")
local Annotations = dofile(selection .. "annotations.lua")

local hold = {}
assert(Lifecycle.dismissOnTap(hold, hold))
assert(not Lifecycle.dismissOnTap(nil, nil))
assert(not Lifecycle.dismissOnTap(hold, {}))
for i = 3, 6 do
    local args = { hold, hold }
    args[i] = true
    assert(not Lifecycle.dismissOnTap(unpack(args, 1, 6)))
end

local clear = { connected = true, selection = 0, blocked = 0 }
local overlap = { connected = true, selection = 4, blocked = 2 }
local detached = { connected = false, selection = 0, blocked = 0 }
local cropped = { connected = true, selection = 0, blocked = 0, cropped = true }
assert(Placement.fits(clear) and not Placement.fits(cropped))
assert(Placement.keepColumn(2, false, detached) and not Placement.keepColumn(2, true, detached))
assert(Placement.keepColumn(1, true, cropped) and not Placement.keepColumn(3, false, cropped))
assert(table.concat(Placement.alternatives(3, false, overlap), ",") == "line,grid")
assert(table.concat(Placement.alternatives(2, false, detached)) == "grid")
assert(#Placement.alternatives(3, true, overlap) == 0)
assert(#Placement.alternatives(5, false, overlap) == 0)
assert(#Placement.alternatives(4, false, clear) == 0)
assert(Placement.accept("line", overlap, clear) and not Placement.accept("line", overlap, overlap))
assert(Placement.accept("grid", overlap, overlap) and not Placement.accept("grid", overlap, detached))
assert(not Placement.accept("grid", overlap, { connected = true, selection = 5, blocked = 0 }))
assert(not Placement.accept("grid", overlap, { connected = true, selection = 0, blocked = 3 }))
local widths, total = Placement.gridWidths({
    { width = 32, height = 60 }, { width = 68, height = 40 }, { width = 36, height = 32 },
}, 2)
assert(total == 130 and table.concat(widths, ",") == "60,68,130")
assert(not Placement.triggerAbove(600, 80, 800, 120))
assert(Placement.triggerAbove(601, 80, 800, 120))
assert(not Placement.triggerAbove(60, 80, 200, 120))
assert(Placement.pageLimit(3, 800, 60) == 2 and Placement.pageLimit(5, 65, 60) == 1)
local size = Placement.pageLimit(7, 240, 60)
local previous, following = Placement.neighbors(1, size, 7)
assert(size == 3 and not previous and following == 4)
previous, following = Placement.neighbors(following, size, 7)
assert(previous == 1 and following == 7)
previous, following = Placement.neighbors(following, size, 7)
assert(previous == 4 and not following)

local root, replacement, failure = {}, {}, {}
local windows = {}
local session = Session.new(Lifecycle, windows, function(dialog) return dialog == root end)
local owner = { selected_text = {}, highlight_dialog = root }
function windows.close(dialog)
    assert(dialog == root and not owner.highlight_dialog)
    session:show(owner, 42, error)
end
function owner:onShowHighlightMenu(index)
    assert(not self._closing_selection_menu and index == 42)
    self.highlight_dialog = replacement
end
assert(session:closeForAction(owner) and owner.highlight_dialog == replacement)
function windows.closeChildren(panel)
    assert(panel == replacement)
    owner.highlight_dialog = root
end
session:runAI(owner, error)
assert(owner.highlight_dialog == root)
function windows.closeChildren(panel) assert(panel == root) end
function windows.isActive(panel) return panel == root end
function owner:onClose() self.highlight_dialog = nil end
local ok, err = pcall(session.runAI, session, owner, function() error(failure) end)
assert(not ok and err == failure and not owner.highlight_dialog)
owner.highlight_dialog = root
session:runAI(owner, function() owner.highlight_dialog = replacement end)
assert(owner.highlight_dialog == replacement)

local defaults = { saved_drawer = "lighten", saved_color = "red" }
local pdf = {
    pos0 = { page = 5 }, pos1 = { page = 6 }, pboxes = {}, ext = {}, text = " text ",
    datetime = "date", color = "blue", drawer = "none", note = "keep", is_extended = true,
}
local inherited, write = Annotations.item(pdf, defaults, true)
assert(inherited.drawer == "none" and inherited.note == "keep" and not write)
assert(inherited.datetime == "date" and inherited.color == "blue")
local marker, save = Annotations.item(pdf, defaults, true, "none", "green")
assert(marker.page == 5 and marker.ext == pdf.ext and marker.pboxes == pdf.pboxes)
assert(not marker.note and not marker.datetime and not marker.color and not save)
local epub = { pos0 = "start", pos1 = "end", text = "word" }
local item, native = Annotations.item(epub, defaults, false)
assert(item.page == "start" and item.drawer == "lighten" and item.color == "red" and not native)

local book, inserted, notices = {}, {}, {}
local reader = { selected_text = pdf }
local context = { paging = true, defaults = defaults }
function book.context() return context end
function book.clean(text) return text:match("^%s*(.-)%s*$") end
function book.chapter(_, position) return "chapter " .. position end
function book.insert(_, entry)
    inserted[#inserted + 1] = entry
    return #inserted
end
function book.notify(_, entry, index, modify)
    assert(inserted[index] == entry)
    notices[#notices + 1] = { index = index, modify = modify }
end
function reader:writePdfAnnotation() error(failure) end
ok, err = pcall(Annotations.save, reader, book, true, "underline")
assert(not ok and err == failure and #inserted == 0 and #notices == 0)
function reader:writePdfAnnotation(operation, entry)
    assert(operation == "save" and #inserted == 0)
    assert(entry.drawer == "underline" and entry.color == "green")
    assert(entry.chapter == "chapter 5" and entry.text == "text")
end
assert(Annotations.save(reader, book, true, "underline", "green") == 1)
assert(#notices == 1 and notices[1].modify and notices[1].index == 1)
assert(Annotations.save(reader, book, true, "none") == 2)
assert(#notices == 2 and not notices[2].modify and not inserted[2].note)
context, reader.selected_text = { rolling = true, defaults = defaults }, epub
local sentence = { pos0 = "first", pos1 = "last", text = "full sentence" }
function book.extend(_, source) assert(source == epub) end
assert(Annotations.save(reader, book, true) == 3 and reader.selected_text == epub)
function book.extend() return sentence end
assert(Annotations.save(reader, book, true) == 4 and reader.selected_text == sentence)
assert(inserted[4].chapter == "chapter first" and inserted[4].text == "full sentence")

function reader:saveHighlightFormatted(extend, style)
    assert(self.selected_text == epub and extend and style == "none")
    error(failure)
end
ok, err = pcall(Annotations.saveBookNote, reader, epub, true)
assert(not ok and err == failure and reader.selected_text == sentence)
reader.saveBookNote = Annotations.saveBookNote
local edited
function reader:saveHighlightFormatted(extend, style)
    assert(extend and style == "none")
    function self:editNote(index, fresh, text)
        assert(not self.selected_text and fresh and text == "draft")
        edited = index
    end
    return 17
end
function reader:clear() self.selected_text = nil end
Annotations.addNote(reader, "draft")
assert(edited == 17)
print("Reading placement, paging, action handoff, PDF save and note ownership passed")
