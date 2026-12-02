local Event = require("ui/event")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")

-- Callers provide the active book and the selection belonging to their result.
local function saveVocabularySelection(word, text, reader, selection, skip_book_note)
    local VocabNotes = package.loaded.vocab_notes
    local message
    if not word or word == "" then
        message = _("No word to add.")
    elseif not VocabNotes then
        message = _("Vocabulary notes not available.")
    else
        local highlight = selection and reader and reader.highlight
        local previous = highlight and highlight.selected_text
        local ok, err = pcall(function()
            local entry = {
                word = word,
                book_title = VocabNotes.getBookTitle(reader),
                note = text,
                time = os.time(),
            }
            local settings = G_reader_settings:readSetting("vocabulary_builder", {})
            if highlight and settings.with_context ~= false then
                highlight.selected_text = selection
                local source = util.cleanupSelectedText(selection.text or "")
                if source ~= "" and source ~= word then entry.highlight = source end
                entry.prev_context, entry.next_context = highlight:getSelectedWordContext(15)
            end
            local saved, save_error = VocabNotes.saveDefinition(entry)
            if not saved then error(save_error or "could not save vocabulary definition", 0) end
        end)
        if highlight then highlight.selected_text = previous end

        if not ok then
            logger.warn("Vocabulary selection could not be saved:", err)
            message = _("Error adding to vocabulary.")
        else
            message = _("Saved to vocabulary builder.")
            if highlight and not skip_book_note then
                highlight.selected_text = selection
                local note_saved, note_error = pcall(function()
                    local index = highlight:saveHighlightFormatted(true, "none", nil)
                    local annotation = index and reader.annotation.annotations[index]
                    if not annotation then error("could not save book note", 0) end
                    annotation.note = text
                    reader:handleEvent(Event:new("AnnotationsModified",
                        { annotation, nb_highlights_added = -1, nb_notes_added = 1 }))
                end)
                highlight.selected_text = previous
                if not note_saved then
                    logger.warn("Vocabulary saved, book note failed:", note_error)
                    message = _("Saved to vocabulary builder, but the book note could not be saved.")
                end
            end
        end
    end
    UIManager:show(Notification:new{ text = message })
end

package.loaded.vocab_selection = saveVocabularySelection
