-- The Reader adapter owns the normal KOReader path. Only PDF contents
-- need a transaction spanning every visible placement.
return function(ReaderHighlight, Selection, notePlacements)
    function ReaderHighlight:getExtendedHighlightPage(pos0, pos1, page)
        if page < pos0.page or page > pos1.page then return {} end
        local boxes = self.document:getTextBoxes(page)
        local start, finish = Selection.bounds(pos0, pos1, page, boxes)
        if not start then return Selection.blankPage(page) end
        local selected = self.document:getTextFromPositions(start, finish)
        local text = selected.text
        if page < pos1.page and text ~= "" then text = text .. " " end
        return { text = text, pboxes = selected.pboxes, pos0 = start, pos1 = finish }
    end

    local original = ReaderHighlight.writePdfAnnotation
    function ReaderHighlight:writePdfAnnotation(action, item, content)
        if item.drawer == "none" then return end -- Note-only items have no markup in the PDF.
        if action == "content" and self.document.is_pdf and self.highlight_write_into_pdf and not self.ui.rolling then
            local placements, problem = notePlacements(item)
            if not placements then error(problem, 0) end
            if #placements > 0 then
                -- MuPDF requires a C string when clearing the annotation contents.
                return self.document:updateHighlightContentsBatch(placements, item.drawer, content or "")
            end
            return
        end
        local pages = self.highlight_write_into_pdf and Selection.visiblePages(item)
        if not pages then return original(self, action, item, content) end
        for _, page in ipairs(pages) do
            local markup = self:getSavedExtendedHighlightPage(item, page)
            original(self, action, markup, content)
            if action == "save" then item.ext[page].pboxes = markup.pboxes end
        end
    end
end
