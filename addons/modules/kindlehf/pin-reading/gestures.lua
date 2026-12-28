local Gestures = {}

local function sameWord(first, last)
    return first and last and type(first.pos0) == "string" and first.pos1
        and first.pos0 == last.pos0 and first.pos1 == last.pos1 and first.text == last.text
end

local function contains(box, pos)
    return box and pos.x >= box.x and pos.x < box.x + box.w
        and pos.y >= box.y and pos.y < box.y + box.h
end

local function wordAt(reader, pos)
    local p = reader.view:screenToPageTransform(pos)
    if not p then return false end
    local ok, word = pcall(reader.document.getWordFromPosition, reader.document, p, true)
    return ok and word and word.word and word.word ~= "" and contains(word.sbox, p)
end

local function tap(native, highlight, state, arg, ges)
    local pin, session = state.current()
    if not session or not ges or highlight.select_mode or highlight.highlight_dialog
            or highlight._current_indicator_pos then
        return native(highlight, arg, ges)
    end
    if state.hold then
        Gestures.cancel(highlight.ui, state, true)
        return true
    end

    -- A released word still owns hold_pos. Let the native handler hit saved
    -- highlights, without treating that old position as a new release.
    local previous, selection = highlight.hold_pos, highlight.selected_text
    highlight.hold_pos = nil
    local ok, handled = pcall(native, highlight, arg, ges)
    if not highlight.hold_pos and highlight.selected_text == selection then
        highlight.hold_pos = previous
    end
    if not ok then error(handled, 0) end
    if handled then return handled end
    if not wordAt(highlight.ui, ges.pos) then return end
    local settings = package.loaded.kindle_button_layouts
    if settings and settings.get and settings.get().clearTap and not session.folded and pin.clear then
        highlight:clear()
        pin.clear(highlight.ui)
    end
    return true
end

-- Reuse an existing visible mark without clearing/repainting it. Compare the
-- range too: another occurrence of the same word must replace the source.
local function repeatHold(highlight, ges, session)
    local old = highlight.selected_text
    if not old or not highlight.is_word_selection or session.folded or highlight.clear_id
            or highlight.select_mode or highlight.highlight_dialog or highlight.view.highlight.disabled
            or not highlight.ui.rolling or not highlight.hold_pos
            or highlight.released_hold_pos ~= highlight.hold_pos then return false end
    if not old.sboxes or not contains(old.sboxes[1], ges.pos) then return false end
    local doc = highlight.ui.document
    local ok, word = pcall(doc.getWordFromPosition, doc, ges.pos, true)
    if not ok or not word or word.pos0 ~= old.pos0 or word.pos1 ~= old.pos1 then return false end
    highlight.hold_pos = highlight.view:screenToPageTransform(ges.pos)
    highlight.hold_screen_pos = ges.pos:copy()
    highlight.released_hold_pos = nil
    highlight:_resetHoldTimer()
    return true
end

local function pan(native, highlight, state, arg, ges)
    local hold = state.hold
    if not hold then
        if highlight.hold_pos and highlight.hold_pos == highlight.released_hold_pos then return true end
        return native(highlight, arg, ges)
    end
    if not contains(highlight.view.dimen, ges.pos) then return true end
    hold.last = ges.pos
    -- A corner reached by a book selection is not a request to change
    -- pages or temporarily switch the document into scroll mode.
    local corners = highlight.allow_corner_scroll
    highlight.allow_corner_scroll = false
    local ok, handled = pcall(native, highlight, arg, ges)
    highlight.allow_corner_scroll = corners
    if not ok then error(handled, 0) end
    if sameWord(hold.word, highlight.selected_text) then
        highlight.is_word_selection = true
    end
    return true
end

function Gestures.cancel(reader, state, restore)
    local hold = state.hold
    if not hold then return end
    state.hold = nil
    reader.highlight:_resetHoldTimer(true)
    reader.highlight:clear()
    if restore then state.mark.restore(reader.highlight, state, hold.mark) end
end

function Gestures.install(reader, state, bind)
    local highlight = reader.highlight
    local clear = highlight.clear
    bind(highlight, "clear", function(self, ...)
        return state.mark.clear(state.refresh, clear, self, ...)
    end)
    local nativeTap = highlight.onTap
    bind(highlight, "onTap", function(self, arg, ges)
        return tap(nativeTap, self, state, arg, ges)
    end)

    local start = highlight.onHold
    bind(highlight, "onHold", function(self, arg, ges)
        local _, session = state.current()
        if not session then return start(self, arg, ges) end
        if contains(session.area, ges.pos) then return true end
        local mark = state.mark.capture(self, session, state)
        local handled = repeatHold(self, ges, session) or start(self, arg, ges)
        if self.hold_pos and not self.select_mode then
            state.hold = {
                word = self.selected_text,
                mark = mark,
                view = session.view,
                channel = session.channel,
            }
        end
        return handled
    end)

    local move = highlight.onHoldPan
    bind(highlight, "onHoldPan", function(self, arg, ges)
        return pan(move, self, state, arg, ges)
    end)

    -- ReaderHighlight discards the release coordinates. Preserve a final
    -- reversal missed by the native hold_pan rate limiter.
    local zone = reader._zones and reader._zones.readerhighlight_hold_release
    if zone then
        local release = zone.handler
        bind(zone, "handler", function(ges)
            local last = state.hold and state.hold.last
            if last and ges and (last.x ~= ges.pos.x or last.y ~= ges.pos.y) then
                highlight:onHoldPan(nil, ges)
            end
            return release(ges)
        end)
    end

    local finish = highlight.onHoldRelease
    bind(highlight, "onHoldRelease", function(self, ...)
        local hold = state.hold
        if not hold then
            if self.hold_pos and self.hold_pos == self.released_hold_pos then return true end
            return finish(self, ...)
        end
        local _, session = state.current()
        if not session or session.view ~= hold.view or session.channel ~= hold.channel
                or not self.selected_text then
            Gestures.cancel(reader, state, true)
            return true
        end
        state.hold = nil
        local handled = finish(self, ...)
        state.mark.afterDismiss(self, state, hold.mark)
        return handled
    end)

    -- Keep native long-final-hold, selection actions, OCR and the phrase
    -- menu. Only the single-word lookup selected by ReaderHighlight changes.
    local lookup = highlight.lookupDictWord
    bind(highlight, "lookupDictWord", function(self)
        local pin, session = state.current()
        local selection = self.selected_text
        if not session or not pin.lookup or not selection or selection.text == "" then
            return lookup(self)
        end
        if sameWord(session.selection, selection) then
            session.selection.sboxes = selection.sboxes
            selection = session.selection
            self.selected_text = selection
        end
        return pin.lookup(reader, session.channel, selection.text, selection)
    end)
end

return Gestures
