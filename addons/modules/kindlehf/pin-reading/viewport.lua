-- Hit-test in document coordinates. A tap never enters the hold recognizer,
-- starts a timer or changes the page geometry.
local Viewport = {}

local function point(pos)
    return { page = pos.page, rotation = pos.rotation, x = pos.x, y = pos.y, zoom = pos.zoom }
end

local function hit(reader, pos)
    local position = reader.view:screenToPageTransform(pos)
    if not position then return end
    local doc = reader.document
    local ok, word = pcall(doc.getWordFromPosition, doc, position, true)
    if not ok or not word or not word.word or not word.word:find("%S") then return end
    -- Kopt can return a nearby word even for whitespace.
    local box = word.sbox
    if not box or position.x < box.x or position.x >= box.x + box.w
            or position.y < box.y or position.y >= box.y + box.h then return end
    if reader.paging then
        if not word.pos or not word.pbox then return end
    elseif not word.pos0 or not word.pos1 then
        return
    end
    return word, position
end

local function repeated(highlight, session, word)
    local old = highlight.selected_text
    if not old or not highlight.is_word_selection or not highlight.hold_pos then return false end
    if old ~= session.selection and not (session.pending and session.pending.selection == old) then
        return false
    end
    if word.pos0 then return old.pos0 == word.pos0 and old.pos1 == word.pos1 end
    local a, b = old.pboxes and old.pboxes[1], word.pbox
    return a and b and old.pos0.page == word.pos.page and a.x == b.x and a.y == b.y
        and a.w == b.w and a.h == b.h
end

-- Mirror ReaderHighlight's native selection shape. PDF uses two independent
-- endpoints; CRE draws exactly the range returned by the non-mutating probe.
local function selectionFor(reader, word)
    local selection = {
        text = word.word, pos0 = word.pos0 or point(word.pos), pos1 = word.pos1 or point(word.pos),
        sboxes = { word.sbox }, pboxes = word.pbox and { word.pbox },
    }
    local language = reader.languagesupport
    if language and language:hasActiveLanguagePlugins() then
        selection = language:improveWordSelection(selection) or selection
    end
    return selection
end

function Viewport.tap(highlight, state, pin, session, ges)
    local reader = highlight.ui
    local word, position = hit(reader, ges.pos)
    if not word or repeated(highlight, session, word) then
        -- A dry CRE hit test can clear the document's drawn range even
        -- though ReaderHighlight still owns it. Restore without refreshing.
        local old = highlight.selected_text
        if reader.rolling and old and old.pos0 and old.pos1 then
            reader.document:getTextFromXPointers(old.pos0, old.pos1, true)
        end
        return
    end
    local previous = state.mark.capture(highlight, session, state)
    local selection = selectionFor(reader, word)
    -- A language plugin may expand different tapped characters to the same range.
    if word.pos0 and (selection.pos0 ~= word.pos0 or selection.pos1 ~= word.pos1) then
        if repeated(highlight, session, selection) then return end
    end
    local mark = {
        position = position, screen = ges.pos:copy(), word = true, start = word.pos0,
        link = reader.link:getLinkFromGes(ges), selection = selection,
    }
    local function apply()
        highlight:clear()
        state.mark.apply(highlight, mark)
    end
    local function rollback(waiting)
        local _, current = state.current()
        if current ~= session or session.selection == selection or highlight.selected_text ~= selection then return end
        highlight:clear()
        state.mark.restore(highlight, state, previous)
        if waiting then
            local restored = highlight.selected_text
            return function()
                local _, live = state.current()
                if live ~= session or highlight.selected_text ~= restored or state.hold or state.closing then return end
                apply()
                return true
            end
        end
    end
    local function request()
        apply()
        return pin.lookup(reader, session.channel, selection.text, selection, rollback)
    end
    local ok, accepted = pcall(request)
    if ok and accepted then return end
    local ticket = session.pending
    if ticket and ticket.selection == selection then pin.cancel(reader, ticket) else rollback() end
    if not ok then error(accepted, 0) end
end

return Viewport
