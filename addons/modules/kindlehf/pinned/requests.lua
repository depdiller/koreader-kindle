local Windows = require("kindle_dialog_ownership")
local load = ...
local Scroll = load("scroll")
local Geometry = load("geometry")
local Refresh = load("refresh")
local Requests = {}
local requests = setmetatable({}, { __mode = "k" })
local progress = setmetatable({}, { __mode = "kv" })

local function marker(text, selection, current, cancel)
    -- ReaderDictionary carries the close callback through Trapper, presets
    -- and showDict. Use its identity, never an ambient "next dialog" flag.
    local function complete()
        if requests[complete] and cancel and current() then cancel() end
        requests[complete] = nil
    end
    requests[complete] = { text = text, selection = selection, current = current }
    return complete
end

-- Trapper routes a second tap to the invisible "Searching..." dialog.
-- Keep the last tap, but let Close interrupt immediately. Keep native cancel
-- and never run two searches against the same ReaderDictionary at once.
local function watch(message, reader, request)
    progress[request] = message
    local native = message.handleEvent
    function message:handleEvent(event)
        local ges = event.handler == "onGesture" and event.args[1]
        if ges and ges.ges == "tap" and ges.pos and request.current() then
            local pin = package.loaded.kindle_pin
            local session = pin.current(reader)
            local buttons = session and session.view._pin_buttons
            if buttons and Geometry.contains(buttons.close, ges.pos) then
                request.tap = nil
                native(self, event)
                if pin.current(reader) == session then pin.close(reader) end
                return true
            end
            if session and self.invisible then
                request.tap = event
                return true
            end
        end
        return native(self, event)
    end
end

local function screenBoxes(reader, selection)
    local highlight = reader.highlight
    local boxes = selection and selection.sboxes
    if boxes and highlight.hold_pos and reader.view and reader.view.pageToScreenTransform then
        local screen = {}
        for i, box in ipairs(boxes) do
            screen[i] = reader.view:pageToScreenTransform(highlight.hold_pos.page, box)
        end
        boxes = screen
    end
    return boxes
end

function Requests.request(reader, channel, text, selection, current)
    if channel == "trans" then
        local bridge = package.loaded.kindle_pin_translation
        if bridge and bridge.request and bridge.request(reader, text, selection) then return true end
        -- A manual query or a disabled panel channel has no live book range.
        -- Never invent one to enable note/card actions.
        require("ui/translator"):showTranslation(text, true, nil, nil, selection ~= nil)
        return true
    end
    local dictionary = reader.dictionary
    if not dictionary then return false end
    local highlight = selection and reader.highlight
    local pin = package.loaded.kindle_pin
    local ticket = current and pin.current(reader).pending
    local done = current and marker(text, selection, current, function() pin.cancel(reader, ticket) end)
    local boxes = screenBoxes(reader, selection)
    local accepted = dictionary:onLookupWord(text, not selection, boxes, highlight, nil, done)
    local message = dictionary.lookup_progress_msg
    if accepted and message and message.invisible and requests[done] and current() then
        watch(message, reader, requests[done])
    end
    return accepted
end

function Requests.capture(view)
    local result = { scroll = Scroll.anchor(view) }
    if view.context then
        result.class = getmetatable(view)
        result.context, result.title = view.context, view.title
        result.text, result.display = view.text, view.display_text
    elseif view.results and not view.images_cleanup_needed then
        -- Image-backed results are owned and freed by the native window.
        result.results, result.index = view.results, view.dict_index
        result.word = view.word
        result.lookup = view.vocabulary_lookup_context
    else
        return
    end
    return result
end

function Requests.reopen(reader, entry, text, selection)
    local pin = package.loaded.kindle_pin
    local view
    if entry.results then
        local source = reader.dictionary
        if not source or selection and reader.highlight.selected_text ~= selection then return false end
        local boxes = screenBoxes(reader, selection)
        local token = pin.current(reader).pending
        local done = marker(text, selection, function()
            local session = pin.current(reader)
            return session and session.pending == token
        end)
        -- Cached data goes through the actual showDict path. This recreates
        -- every callback and the parent/child relationship of the new dialog.
        -- A nested bword:// lookup clears the dictionary's highlight.
        -- Rebind only the live book range while rebuilding this article.
        local start, old = source._lookup_start_time, source.highlight
        source._lookup_start_time, source.highlight = nil, selection and reader.highlight
        local ok, err = pcall(source.showDict, source, entry.word, entry.results,
            boxes, nil, done, entry.lookup)
        source._lookup_start_time = start
        if not ok then
            source.highlight = old
            error(err, 0)
        end
        view = source.dict_window
        if not view or not view._pin_session then return false end
        if view.dict_index ~= entry.index then view:changeDictionary(entry.index) end
    else
        local context = entry.context
        if not entry.class.create or context.live_range and not context.live_range() then return false end
        view = entry.class.create(context, entry.title, entry.text, entry.display)
        if not pin.attach(view, reader, "trans", text, selection) then return false end
        Windows.show(reader, view)
    end
    Scroll.seek(view, entry.scroll)
    return true
end

function Requests.install(pin, Dictionary, QuickLookup)
    local init = QuickLookup.init
    function QuickLookup:init()
        if self.ui and pin.current(self.ui) then
            Refresh.construct(init, self)
        else
            init(self)
        end
        local origin = self.vocabulary_lookup_context
        if self.is_wiki or self.is_wiki_fullpage or self.selected_link
                or origin and origin.parent or not self.ui or not self.ui.highlight then return end
        local request = requests[self.dict_close_callback]
        if self.dict_close_callback and not request then return end
        local text = request and request.text or self._book_selection and self._book_selection.text or self.word
        pin.attach(self, self.ui, "dict", text, self._book_selection)
    end

    local function obsolete(source, done)
        local request = requests[done]
        if request and (not request.current() or request.selection and
                source.ui.highlight.selected_text ~= request.selection) then
            local message = progress[request]
            if message and source.lookup_progress_msg == message then
                source:dismissLookupInfo()
            elseif Windows.isActive(message) then Windows.close(message) end
            return true
        end
    end

    local no_results = Dictionary.showNoResultsDialog
    function Dictionary:showNoResultsDialog(word, names, fuzzy, boxes, link, done, ...)
        if obsolete(self, done) then return true end
        local session = pin.current(self.ui)
        local layouts = session and package.loaded.kindle_button_layouts
        if layouts and layouts.get and (requests[done] or self.highlight == self.ui.highlight and not link and not done)
                and layouts.get().channels ~= "trans" then
            return false
        end
        return no_results(self, word, names, fuzzy, boxes, link, done, ...)
    end

    local show = Dictionary.showDict
    function Dictionary:showDict(word, results, boxes, link, done, ...)
        if obsolete(self, done) then return end
        local request = requests[done]
        if request and request.tap then
            local event = request.tap
            request.tap = nil
            self:dismissLookupInfo()
            pin.current(self.ui).view:handleEvent(event)
            -- A new lookup owns its own progress dialog. Never dismiss it
            -- when rejecting this superseded result.
            if not request.current() then return end
        end
        return show(self, word, results, boxes, link, done, ...)
    end
end

return Requests
