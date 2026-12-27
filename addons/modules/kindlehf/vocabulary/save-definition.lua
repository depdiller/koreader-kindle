-- One request may outlive several comparison pages. Keep the write and its
-- completion separate so retrying cleanup cannot insert another card.
local function copy(entry)
    local result = {}
    for key, value in pairs(entry) do result[key] = value end
    return result
end

local function capture(notes, word, text, reader, selection, options)
    local source = options.entry or options.source_entry
    local entry
    if source then
        entry = copy(source)
        entry.word = entry.word or word
        entry.note = text
    else
        local ok
        ok, entry = pcall(notes.capture, word, text, reader, selection)
        if not ok then return nil, entry end
    end
    entry.definition_kind = options.definition_kind or entry.definition_kind
    entry.definition_word = options.definition_word or entry.definition_word
    return entry
end

local function current(options, ports)
    return (not options.owner or ports.active(options.owner)) and (not options.current or options.current())
end

local function saveAction(entry, options, ports)
    local writing, committed, finishing = false, false, false
    local function finish(dialog)
        finishing = true
        if dialog then
            local closed, err = pcall(ports.close, dialog)
            if not closed then
                finishing = false
                error(err, 0)
            end
        end
        if options.on_saved and current(options, ports) then options.on_saved() end
        if options.success_message ~= false then ports.report("saved", options.success_message) end
    end

    return function(expected, dialog)
        if writing or finishing then return end
        if committed then return finish(dialog) end
        if dialog and not ports.active(dialog) then return end
        if not current(options, ports) then return end
        local pending = entry
        if expected then
            pending = copy(entry)
            pending.id, pending.word = expected.id, expected.word
        end
        writing = true
        local ok, saved, result = pcall(ports.notes.saveDefinition, pending, expected)
        writing = false
        if not ok then error(saved, 0) end
        if saved then
            committed = true
            finish(dialog)
        elseif result == "changed_card" or result == "missing_card" then
            if dialog then ports.close(dialog) end
            ports.report("conflict")
        elseif result == "missing_source" then
            ports.report("missing_source")
        else
            ports.report("write_error", options.save_error, result)
        end
    end
end

return function(word, text, reader, selection, options, ports)
    options = type(options) == "table" and options or {}
    if not current(options, ports) then return end
    if not word or not word:find("%S") or not text or not text:find("%S") then
        return ports.report("invalid")
    end
    if not ports.notes then return ports.report("unavailable") end
    local entry, problem = capture(ports.notes, word, text, reader, selection, options)
    if not entry then return ports.report("capture_error", nil, problem) end

    local save = saveAction(entry, options, ports)
    if options.expected then return save(options.expected) end
    if not entry.source then return ports.report("missing_source") end
    local existing, err = ports.notes.getCards(entry.word)
    if not existing then
        ports.report("read_error", options.save_error, err)
    elseif #existing == 0 then
        save()
    elseif not ports.compare then
        ports.report("unavailable")
    else
        local shown = ports.compare(entry.word, options.owner, reader, {
            entry = entry, save = save,
            preview = function(dialog) ports.preview(dialog, text) end,
        })
        if not shown then ports.report("not_shown", nil, entry.word) end
    end
end
