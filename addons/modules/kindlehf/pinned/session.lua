-- A reader owns one slot, not a stack of parked (still actionable) dialogs.
-- A request may yield. Keep the last working view until its successor attaches.
return function(ports)
    local Pin = {}
    local active = setmetatable({}, { __mode = "k" })

    function Pin.current(reader)
        return active[reader]
    end

    local function enabled(channel)
        local cfg = ports.settings()
        return cfg and cfg.showPin and (cfg.channels == "both" or cfg.channels == channel)
    end

    local function replace(session, view, channel, text, selection)
        local old = session.view
        if session.text ~= text or session.selection ~= selection then
            session.cache = {}
        elseif old and session.channel ~= channel then
            session.cache[session.channel] = ports.capture(old)
        end
        -- A native window keeps its close callback and therefore its ticket
        -- until dismissal. Drop the rollback pointing at the retired view now.
        if session.pending then session.pending.rollback, session.pending.previous = nil, nil end
        session.pending = nil
        session.view, session.channel = view, channel
        session.text, session.selection = text, selection
        view._pin_session = session
        ports.render(session)
        if old then
            old._pin_session = nil
            ports.retire(old, selection ~= nil)
        end
    end

    function Pin.attach(view, reader, channel, text, selection)
        if not reader or not reader.document or not enabled(channel) or view._pin_origin then return end
        local session = active[reader]
        if session then
            local request = session.pending
            local requested = request and request.channel == channel and request.text == text
                and request.selection == selection
            -- Do not consume a lookup from an article, a link or a translated fragment.
            if not requested and not (selection and selection == reader.highlight.selected_text) then return end
        end
        view._pin_origin = { reader = reader, channel = channel, text = text, selection = selection }
        ports.bind(view, Pin)
        if session then replace(session, view, channel, text, selection) end
        return true
    end

    local function release(view)
        local session = view._pin_session
        if not session or session.view ~= view or active[session.reader] ~= session then return end
        local reader = session.reader
        Pin.cancel(reader, session.pending)
        active[reader], view._pin_session = nil, nil
        session.pending, session.view, session.cache = nil, nil, nil
        return reader
    end

    function Pin.detach(view)
        local reader = release(view)
        if reader then ports.detach(reader) end
    end

    function Pin.toggle(view)
        local origin = view._pin_origin
        if not origin or not ports.visible(view) then return end
        local reader = origin.reader
        local session = active[reader]
        if session then
            if session.view ~= view then return end
            Pin.cancel(reader, session.pending)
            if session.selection and reader.highlight.selected_text ~= session.selection then
                return Pin.close(reader)
            end
            if view.selected_translation then view:clearTranslationSelection() end
            Pin.detach(view)
            view._pin_disabled = not enabled(origin.channel)
            ports.restore(view)
        elseif enabled(origin.channel) then
            if view.selected_translation then view:clearTranslationSelection() end
            if not ports.attach(reader) then return end
            session = { reader = reader, expanded = false }
            active[reader] = session
            replace(session, view, origin.channel, origin.text, origin.selection)
        end
        return true
    end

    function Pin.close(reader)
        local session = active[reader]
        if not session then return end
        local view = session.view
        -- Invalidate pending replies immediately but keep the word-sized
        -- refresh hook until native close has cleared the source range.
        release(view)
        local ok, err = pcall(ports.retire, view, false)
        ports.detach(reader)
        if not ok then error(err, 0) end
        return true
    end

    function Pin.setExpanded(reader, expanded)
        local session = active[reader]
        if not session or session.expanded == expanded then return end
        if session.view.selected_translation then session.view:clearTranslationSelection() end
        session.expanded = expanded
        ports.render(session)
        return true
    end

    function Pin.collapse(reader)
        return Pin.setExpanded(reader, false)
    end

    -- A page turn invalidates a request for the previous range. The last
    -- article stays readable, but no longer owns a selection on the new page.
    function Pin.clear(reader)
        local session = active[reader]
        if session then session.pending, session.guard = nil, nil end
    end

    function Pin.place(reader, at_top)
        local session = active[reader]
        if not session or (session.at_top or false) == at_top then return end
        session.at_top = at_top
        ports.render(session)
        return true
    end

    function Pin.cancel(reader, ticket)
        local session = active[reader]
        if not session or not ticket or session.pending ~= ticket then return end
        session.pending = nil
        if ticket.rollback then ticket.rollback() end
    end

    function Pin.lookup(reader, channel, text, selection, rollback, previous)
        local session = active[reader]
        if not text or text == "" or not session then return end
        if selection and selection ~= reader.highlight.selected_text then return end
        if not enabled(channel) then return ports.request(reader, channel, text, selection) end
        local same = session.text == text and session.selection == selection
        if same and session.channel == channel and not ports.missing(session.view) then
            session.pending = nil
            return true
        end
        local ticket = {
            channel = channel, text = text, selection = selection,
            rollback = rollback, previous = previous,
        }
        session.pending = ticket
        local cached = same and session.cache[channel]
        if cached and ports.reopen(reader, cached, text, selection) then return true end
        local accepted = ports.request(reader, channel, text, selection, function()
            return active[reader] == session and session.pending == ticket
        end)
        if not accepted and session.pending == ticket then session.pending = nil end
        return accepted
    end

    function Pin.switch(reader)
        local session = active[reader]
        if not session then return end
        local channel = session.channel == "dict" and "trans" or "dict"
        if not enabled(channel) then return end
        local selection = session.selection
        if selection ~= reader.highlight.selected_text then selection = nil end
        return Pin.lookup(reader, channel, session.text, selection)
    end

    function Pin.settingsChanged()
        local cfg = ports.settings()
        for reader, session in pairs(active) do
            local view = session.view
            -- Applying a layout must never send a book selection to a service.
            if not cfg or not cfg.showPin or not enabled(session.channel) then
                Pin.toggle(view)
            else
                if session.pending and not enabled(session.pending.channel) then Pin.cancel(reader, session.pending) end
                ports.render(session)
            end
        end
    end

    return Pin
end
