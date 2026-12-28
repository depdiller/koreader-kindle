-- The Pin controller is installed after the translator. Resolve it at use
-- time, including on return from Wi-Fi or the translation subprocess.
local Bridge = {}
local latest = setmetatable({}, { __mode = "k" })

local function installed()
    local pin = package.loaded.kindle_pin
    if pin and pin.current and pin.attach and pin.detach then return pin end
end

local function controller()
    local pin = installed()
    local layouts = package.loaded.kindle_button_layouts
    if not pin or not layouts or not layouts.get then return end
    local config = layouts.get()
    if config.showPin and config.channels ~= "dict" then return pin end
end

local function liveRange(context, snapshot)
    local selection = context.selection
    local highlight = context.reader.highlight
    if not selection then
        -- A typed query has a document owner, but no book note or card target.
        return function()
            return context.reader.document == context.document and context.reader.highlight == highlight
        end
    end
    local intact = snapshot(selection)
    return function()
        if context.reader.document ~= context.document or context.reader.highlight ~= highlight then return false end
        if not intact(selection) then return false end
        return highlight.selected_text == selection or context.detached_selection and not highlight.selected_text
    end
end

-- A token distinguishes two requests for the very same occurrence. Capture
-- the outgoing view too: switching back to Dictionary invalidates a reply.
local function watch(context, pin, session, snapshot)
    local reader = context.reader
    local anchor = reader.highlight and reader.highlight.selected_text
    local previous = session and session.view
    local channel = session and session.channel
    local ticket = session and session.pending
    local token = {}
    latest[reader] = token
    context.live_range = liveRange(context, snapshot)
    if ticket and ticket.channel == "trans" then
        context.on_defer = function()
            ticket.deferred = true
            local resume = ticket.rollback and ticket.rollback(true)
            return function()
                if latest[reader] ~= token or controller() ~= pin or pin.current(reader) ~= session
                        or session.pending ~= ticket then return false end
                ticket.deferred = nil
                return not resume or resume()
            end
        end
        context.on_failure = function() pin.cancel(reader, ticket) end
    end
    context.is_current = function()
        if latest[reader] ~= token or controller() ~= pin or not context.live_range() then return false end
        if pin.current(reader) ~= session then return false end
        if not context.selection and reader.highlight and reader.highlight.selected_text ~= anchor then return false end
        return not session or session.view == previous and session.channel == channel
            and session.pending == ticket
    end
end

function Bridge.ordinary(context, snapshot)
    if not context.selection or context.annotation_index then return end
    local pin = controller()
    if not pin then return end
    local session = pin.current(context.reader)
    if session then context.pinned = true end
    watch(context, pin, session, snapshot)
end

local function matches(reader, selection, text)
    local original = selection.text
    if not original or original == "" or original == text then return true end
    -- A dictionary query can have its punctuation trimmed by KOReader.
    local dictionary = reader.dictionary
    return dictionary and dictionary.cleanSelection
        and dictionary:cleanSelection(original) == dictionary:cleanSelection(text)
end

function Bridge.adapter(capture, schedule, snapshot)
    local function request(reader, text, selection)
        local pin = controller()
        if not pin or not reader or not reader.document then return false end
        if type(text) ~= "string" or not text:find("%S") then return false end
        local session = pin.current(reader)
        if not session then return false end
        local ticket = session.pending
        if not selection then
            if not ticket or ticket.channel ~= "trans" or ticket.text ~= text or ticket.selection then
                return false
            end
        elseif not matches(reader, selection, text) then
            return false
        end
        -- Bypass ReaderHighlight:translate, which may extend the EPUB range
        -- before the user has asked to translate that whole segment.
        local context = capture(text, selection ~= nil)
        if not selection then
            context.from_book = true
            context.selection = nil
            context.word = nil
        end
        if context.reader ~= reader or context.selection ~= selection then return false end
        context.pinned = true
        watch(context, pin, session, snapshot)
        schedule(context)
        return true
    end
    return { request = request }
end

function Bridge.attach(view, reader)
    local context = view.context
    context.is_current, context.on_failure, context.on_defer = nil, nil, nil
    local pin = controller()
    if pin and reader and context.live_range and not context.detached_selection then
        pin.attach(view, reader, "trans", context.original, context.selection)
    end
end

function Bridge.current(view)
    local context = view.context
    if not context.live_range then return true end
    local pin = installed()
    local session = pin and pin.current(context.reader)
    if session then return session.view == view and session.channel == "trans" and controller() == pin end
    return not context.pinned
end

-- Page turns retire the book range, not the article. Only actions that
-- create a book note or capture its location for Vocabulary need this guard.
function Bridge.canWrite(context)
    if not context.live_range then return true end
    local selection = context.selection
    return selection and selection.pos0 and selection.pos1 and context.live_range()
end

function Bridge.saveAction(context, save)
    if not context.live_range or not save then return save end
    if not Bridge.canWrite(context) then return end
    return function(word, text, reader, source, options)
        if source ~= context.selection or not Bridge.canWrite(context) then return end
        -- A pending Replace dialog can outlive the range and the selected text.
        local current = options.current
        options.current = function()
            return current() and Bridge.canWrite(context)
        end
        return save(word, text, reader, source, options)
    end
end

-- ReaderDictionary registers its lookup as a reader child. Keep an unrelated
-- ordinary dictionary open, even when it happens to contain the same word.
local function closeLookup(view, reader, windows)
    -- Closing a second lookup can clear dict_window while the first one
    -- remains a reader child. Snapshot because close mutates the registry.
    local children = reader._kindle_dialog_children or {}
    local owned = {}
    for i = #children, 1, -1 do
        local child = children[i]
        local source = child.vocabulary_lookup_context
        if source and source.parent == view then owned[#owned + 1] = child end
    end
    for _, child in ipairs(owned) do
        if windows.ownerOf(child) == reader then windows.close(child) end
    end
end

function Bridge.detach(view, windows)
    local pin = installed()
    local context = view.context
    if not pin or not context.live_range then return false end
    local session = pin.current(context.reader)
    closeLookup(view, context.reader, windows)
    pin.detach(view)
    -- Only the controller may clear the selection when exchanging panels.
    return context.pinned or session ~= nil or not context.live_range()
end

return Bridge
