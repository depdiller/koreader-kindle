local UI = require("ui/uimanager")

return function(controls, pdfControls)
    local top, rect, tap, key, editor = controls.top, controls.rect, controls.tap, controls.key, controls.editor
    local keyboard, save = controls.keyboard, controls.save
    local openPDF, verifyContents = pdfControls.openPDF, pdfControls.verifyContents

    local function failure(reader, probe, phase, action, repair)
        local item = assert(reader.annotation.annotations[1])
        local pdf = reader.document
        local old = item.note
        local draft = phase .. " " .. action
        local label = phase .. "-" .. action
        item.datetime = "2024-01-01 10:00:00"
        reader.highlight:editNote(1)
        local edit = editor()
        assert(edit:getInputText() == old)
        edit:setInputText(draft, true)
        local calls = 0
        local seam = phase == "cache" and "resetTileCacheValidity" or "_writeNotePlacement"
        local previous = rawget(pdf, seam)
        pdf[seam] = function(self, update, index, value)
            if phase ~= "cache" then
                if index ~= 2 then return update(index, value) end
                if phase == "after" then update(index, value) end
            end
            calls = calls + 1
            error("Injected " .. label)
        end
        local ok, trace = pcall(save, edit)
        pdf[seam] = previous
        if not ok then error(trace, 0) end
        local notice = top()
        assert(calls == 1 and notice.text == "Could not save this note. Your draft is still open.", label)
        assert(edit:getInputText() == draft and item.note == old)
        local size = rect(notice.movable.dimen)
        probe("notes.editor/preview-and-save-failure", "note-notice-" .. label, trace .. "/" .. size .. "/" .. notice.text)
        UI:close(notice)
        probe("notes.editor/new-edit-and-keyboard", "note-failed-" .. label, draft .. "/" .. keyboard(edit))
        -- The release committed the draft before reporting a cache failure.
        local release = phase == "cache" and os.getenv("KINDLE_ACCEPT_SIDE") == "base"
        local failed = verifyContents(reader, release and draft or old)
        if action == "retry" then
            trace = save(edit)
        else
            trace = tap(key(edit,"close"))
        end
        local expected = action == "retry" and draft or old
        assert(not UI:isWidgetShown(edit) and not edit:isKeyboardVisible() and item.note == expected)
        reader = openPDF(reader, pdf.file)
        assert(reader.annotation.annotations[1].note == expected)
        local stored = require("docsettings"):open(reader.document.file):readSetting("annotations")
        assert(stored[1].note == expected)
        local persisted = verifyContents(reader, release and action == "cancel" and draft or expected)
        if phase == "cache" then
            local result = table.concat({failed, persisted, reader.annotation.annotations[1].note, stored[1].note}, "/")
            if action == "cancel" then
                repair("cache-cancel", result)
                return reader
            end
            repair("cache-retry", result)
        end
        probe("reader.pdf-range/write-delete-and-partial-failure", "pdf-reopened-" .. label,
            trace .. "/" .. stored[1].note .. "/" .. persisted)
        return reader
    end

    return failure
end
