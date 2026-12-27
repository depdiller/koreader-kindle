local function getBookTitle(ui)
    local props = ui and ui.doc_props
    if props then
        local title, authors = props.title, props.authors
        if title and title ~= "" then
            return authors and authors ~= "" and title .. " - " .. authors or title
        end
        if props.display_title and props.display_title ~= "" then return props.display_title end
    end
    local file = ui and ui.document and ui.document.file
    local name = file and file:match("([^/]+)$")
    if name then return name:match("^(.+)%.[^.]+$") or name end
end

local function canLocate(reader, position)
    local document = reader and reader.document
    if not document then return false end
    if type(position) == "number" and reader.paging then
        return position >= 1 and position % 1 == 0 and position <= document.info.number_of_pages
    end
    if type(position) == "string" and reader.rolling then
        local ok, valid = pcall(document.isXPointerInDocument, document, position)
        return ok and valid
    end
    return false
end

-- Keep native PDF coordinates independent of the current zoom and rotation.
local function validNativePosition(reader, page, x, y)
    return canLocate(reader, page)
        and type(x) == "number" and math.abs(x) < math.huge
        and type(y) == "number" and math.abs(y) < math.huge
end

local function packNativePosition(reader, pos)
    if type(pos) == "table" and validNativePosition(reader, pos.page, pos.x, pos.y) then
        return { pos.page, pos.x, pos.y }
    end
end

local function unpackNativePosition(reader, pos)
    if type(pos) == "table" and validNativePosition(reader, pos[1], pos[2], pos[3]) then
        return { page = pos[1], x = pos[2], y = pos[3] }
    end
end

local function captureContext(reader, selection, entry)
    local document, highlight = reader.document, reader.highlight
    local active = highlight.selected_text
    local restore_source = active and active.pos0 == selection.pos0 and active.pos1 == selection.pos1
    -- CRE context extraction replaces its selection. Only draw a range the reader still owns.
    local ok, prev, next_text = pcall(document.getSelectedWordContext, document,
        selection.text, 15, selection.pos0, selection.pos1, restore_source)
    if reader.rolling and active and active.pos0 and active.pos1 and (not restore_source or not ok) then
        pcall(document.getTextFromXPointers, document, active.pos0, active.pos1, true)
    end
    if ok then entry.prev_context, entry.next_context = prev, next_text end
end

local function encodedSource(reader, entry, selection, fingerprint, encode)
    local file, quote, word = reader.document.file, selection.text, entry.word
    local pos0 = selection.pos0
    local position = type(pos0) == "table" and pos0.page or pos0
    if not fingerprint or not canLocate(reader, position) then return end

    local props = reader.doc_props or {}
    -- An array keeps the encoding stable for identical source snapshots.
    local source = {
        file, fingerprint, position, quote or word,
        props.title or props.display_title or entry.book_title or "", props.authors or "",
    }
    local pos1 = selection.pos1
    if reader.rolling and canLocate(reader, pos1) then
        source[7] = { pos0, pos1 }
    elseif reader.paging then
        local first, last = packNativePosition(reader, pos0), packNativePosition(reader, pos1)
        if first and last then source[7] = { first, last } end
    end
    return encode(source)
end

return function(lfs, fingerprintOf, encode, readSource, withContext)
    local function capture(word, text, reader, selection)
        local entry = { word = word, note = text, book_title = getBookTitle(reader) }
        local document = reader and reader.document
        if not document then return entry end
        local file = document.file
        local fingerprint = reader._vocab_open_fingerprint
        if not (file and fingerprint and lfs.attributes(file, "mode") == "file" and fingerprintOf(file) == fingerprint) then
            fingerprint = nil
        end
        if fingerprint then entry.book_identity = { file, fingerprint } end
        if not selection then return entry end

        if withContext() and reader.highlight then captureContext(reader, selection, entry) end
        if selection.text and selection.text ~= word then entry.highlight = selection.text end
        entry.source = encodedSource(reader, entry, selection, fingerprint, encode)
        return entry
    end

    local function resolveSource(card, reader)
        local source = readSource(card.source)
        local document = reader and reader.document
        if not (source and document and document.file == source[1]
                and reader._vocab_open_fingerprint == source[2]) then return end
        local path = source[1]
        local saved_attributes = lfs.attributes(path)
        if not (saved_attributes and saved_attributes.mode == "file") then return end

        local function sourceMatches()
            local attributes = lfs.attributes(path)
            return attributes and attributes.mode == "file"
                and attributes.dev == saved_attributes.dev and attributes.ino == saved_attributes.ino
                and attributes.size == saved_attributes.size and attributes.modification == saved_attributes.modification
                and attributes.change == saved_attributes.change
        end
        if fingerprintOf(path) == source[2] and canLocate(reader, source[3]) and sourceMatches() then
            local position, range = source[3], source[7]
            if reader.rolling then
                if type(range) == "table" and range[1] == position and canLocate(reader, range[2])
                        and document:compareXPointers(position, range[2]) == 1 then
                    return position, sourceMatches, range
                end
                return position, sourceMatches, { position, quote = source[4] }
            elseif type(range) == "table" then
                local first, last = unpackNativePosition(reader, range[1]), unpackNativePosition(reader, range[2])
                if first and last and first.page == position and first.page <= last.page then
                    return position, sourceMatches, { first, last }
                end
            end
            return position, sourceMatches
        end
    end

    return {
        capture = capture,
        resolveSource = resolveSource,
        getBookTitle = getBookTitle,
    }
end
