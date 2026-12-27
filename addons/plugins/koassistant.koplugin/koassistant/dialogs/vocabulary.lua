local _ = require("koassistant_gettext")
local logger = require("logger")
local util = require("util")

local function captureVocabularySource(text, ui, features, metadata)
    local notes = package.loaded.vocab_notes
    if not notes or not text or text == "" then return end
    -- Freeze the source before the response, while the selection still belongs to this book.
    local selection = features.selection_data
    if selection and ui and ui.document and not features._no_context_available then
        local selected_word = selection.text and util.trim(selection.text:gsub("%s+", " "))
        local word = selected_word and selected_word ~= "" and selected_word or text
        local ok, entry = pcall(notes.capture, word, nil, ui, selection)
        if ok then return entry end
        logger.warn("KOAssistant: failed to capture Vocabulary source", entry)
    end
    return { word = text, book_title = metadata and metadata.title or _("AI lookup") }
end

return captureVocabularySource
