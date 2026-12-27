local Annotations = {}

-- Only an explicit marker request strips source metadata. An existing item
-- whose drawer happens to be "none" still keeps its original metadata.
function Annotations.item(selection, defaults, paging, style, color)
    local note_only = style == "none"
    local item = {
        page = paging and selection.pos0.page or selection.pos0,
        pos0 = selection.pos0,
        pos1 = selection.pos1,
        drawer = style or selection.drawer or defaults.saved_drawer,
        datetime = not note_only and selection.datetime or nil,
        color = not note_only and (color or selection.color or defaults.saved_color) or nil,
        note = not note_only and selection.note or nil,
    }
    if paging then
        item.pboxes = selection.pboxes
        item.ext = selection.ext
    end
    return item, paging and item.drawer ~= "none"
end

-- The reader supplies the live selection and the late-bound PDF writer.
-- Book operations are supplied by the adapter, including the notification.
function Annotations.save(reader, book, extend, style, color)
    if reader.hold_pos and not reader.selected_text then reader:highlightFromHoldPos() end
    local source = reader.selected_text
    if not source or not source.pos0 or not source.pos1 then return end
    local context = book.context(reader)
    if context.rolling and extend then
        local extended = book.extend(reader, source)
        if extended then reader.selected_text = extended end
        source = reader.selected_text
    end
    local item, write_pdf = Annotations.item(source, context.defaults, context.paging, style, color)
    item.text = book.clean(source.text)
    local position = source.pos0
    if not context.rolling then position = position.page end
    item.chapter = book.chapter(reader, position)
    if write_pdf then reader:writePdfAnnotation("save", item) end
    local index = book.insert(reader, item)
    book.notify(reader, item, index, style ~= "none" and reader.selected_text.is_extended)
    return index
end

function Annotations.saveBookNote(self, selection, extend_to_sentence)
    local previous = self.selected_text
    self.selected_text = selection or previous
    local ok, index = pcall(self.saveHighlightFormatted, self, extend_to_sentence, "none")
    self.selected_text = previous
    if not ok then error(index, 0) end
    return index
end

function Annotations.addNote(self, text)
    local index = self:saveBookNote(nil, true)
    if not index then return end
    if text then
        self:clear()
    end
    self:editNote(index, true, text)
end

return Annotations
