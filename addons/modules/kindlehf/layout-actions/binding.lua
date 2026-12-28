local Windows = require("kindle_dialog_ownership")
local base = require("datastorage"):getDataDir() .. "/patches/kindlehf/"
local ready = dofile(base .. "vocabulary/storage/dictionary-action.lua")

local snapshot = dofile(base .. "lookup/source.lua").snapshot

-- The native Vocabulary plugin captures the source when it receives
-- DictButtonsReady. A reused view needs a new binding even for the same word.
local function identity(view)
    local reader, context = view.ui, view.vocabulary_lookup_context
    local entry = context and context.entry
    local word, document = view.word, reader and reader.document
    local source, original = entry and entry.source, entry and entry.word
    local article = view.results[view.dict_index]
    local definition = article and article.definition
    local selection = view._book_selection or view.highlight and view.highlight.selected_text
    local intact = selection and snapshot(selection)
    local function canRebind()
        if view.ui ~= reader or reader and reader.document ~= document then return false end
        local current = view.vocabulary_lookup_context
        local candidate = current and current.entry
        if not candidate then return true end
        -- A book without a fingerprint has no encoded source. Reusing the
        -- same entry must still validate its original word and coordinates.
        if candidate ~= entry and (not source or candidate.source ~= source) then return true end
        if word ~= view.word or candidate.word ~= original or candidate.source ~= source then return false end
        local range = view._book_selection or view.highlight and view.highlight.selected_text
        if not range or not selection then return range == selection end
        return intact(range)
    end
    local function matches()
        if view.ui ~= reader or reader and reader.document ~= document then return false end
        if view.word ~= word or view.vocabulary_lookup_context ~= context then return false end
        if context and context.entry ~= entry then return false end
        if view.results[view.dict_index] ~= article or article and article.definition ~= definition then return false end
        if selection and not intact(selection) then return false end
        if view._book_selection and view._book_selection ~= selection then return false end
        return not entry or entry.word == original and entry.source == source
    end
    return matches, canRebind
end

local function install(view, spec, native)
    local matches, canRebind = identity(view)
    view._layout_binding = matches
    local function active()
        local session = view._pin_session
        if session and (session.view ~= view or session.empty or session.pending) then return false end
        return view._layout_binding == matches and matches() and Windows.isActive(view)
    end
    local function guard(run)
        return function(...)
            if active() then return run(...) end
        end
    end
    local refresh, open = view.refreshVocabularyAction, view.openVocabularyCards
    if open then view.openVocabularyCards = guard(open) end
    if refresh then
        view.refreshVocabularyAction = guard(function()
            view._vocabulary_card_count = nil
            refresh(view)
            if not view._vocabulary_card_count then view:updateVocabularyStatus(0) end
        end)
    end
    spec.callback = guard(native.callback)
    spec.hold_callback = native.hold_callback and guard(native.hold_callback)
    return canRebind
end

local function protect(view, spec)
    local canRebind = install(view, spec, spec)
    function view:_layout_sync()
        if self._layout_binding and self._layout_binding() then return end
        Windows.closeChildren(self)
        self._layout_binding = nil
        self.openVocabularyCards, self.refreshVocabularyAction = nil, nil
        self._vocabulary_card_count = nil
        local buttons = {}
        if canRebind() then ready(nil, self, buttons) end
        local native = buttons[1] and buttons[1][1]
        if native then canRebind = install(self, spec, native) end
        if not self._vocabulary_card_count then self:updateVocabularyStatus(0) end
        -- ButtonTable delegates taps to the spec but copies the hold callback.
        local button = self.button_table:getButtonById("vocabulary")
        if button then button.hold_callback = spec.hold_callback end
        return true
    end
end

return protect, snapshot
