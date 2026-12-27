-- Bind one selection to the article and document present at hold release.
-- A successful write dismisses the selection. Cancellation and failure keep it.
local Definition = {}

function Definition.commands(request, ports)
    local function lookup()
        ports.close(true)
        ports.lookup(request.text, 0)
    end

    local function note()
        ports.close()
        local selection = ports.source()
        if selection then ports.edit(selection, request.text) end
    end

    local function copy()
        ports.close()
        ports.copy(request.text)
    end

    local function save()
        ports.save(request.word, request.text, request.reader, ports.source(), {
            entry = request.entry,
            definition_kind = "dictionary",
            definition_word = request.headword,
            owner = ports.popup(),
            current = ports.current,
            on_saved = function()
                ports.close()
                ports.refresh()
            end,
        })
    end

    return {
        word = request.word,
        current = ports.current,
        lookup_selection = lookup,
        book_note = ports.edit and ports.source() and note,
        copy_selection = ports.copy and copy,
        save_definition = ports.save and save,
    }
end

return Definition
