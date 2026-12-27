local UI = require("ui/uimanager")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Screen = require("device").screen
local time = require("ui/time")

local function top()
    return UI:getTopmostVisibleWidget()
end

local function rect(b)
    assert(b.w > 0 and b.h > 0 and b.x >= 0 and b.y >= 0
        and b.x + b.w <= Screen:getWidth() and b.y + b.h <= Screen:getHeight(),
        "Offscreen control " .. tostring(b))
    return ("%d,%d,%d,%d"):format(b.x, b.y, b.w, b.h)
end

local function tap(button)
    UI:forceRePaint()
    local b = button.dimen
    local x, y = b.x + math.floor(b.w/2), b.y + math.floor(b.h/2)
    local trace = rect(b) .. "@" .. x .. "," .. y
    UI:sendEvent(Event:new("Gesture", { ges = "tap", pos = Geom:new{x=x,y=y}, time = time.now() }))
    UI:forceRePaint()
    return trace
end

local function key(dialog, id)
    return assert(dialog.button_table:getButtonById(id), id)
end

local function row(view, i, j)
    local layout = view.button_table.buttons_layout
    return layout[#layout - #view.buttons_table + i][j]
end

local function editor()
    for w in UI:topdown_widgets_iter() do
        if w._input_widget then return w end
    end
    error("Missing note editor")
end

local function keyboard(edit)
    UI:forceRePaint()
    local kb = edit._input_widget.keyboard
    assert(edit:isKeyboardVisible() and UI:isWidgetShown(kb) and edit._input_widget.focused)
    local frame = edit.dialog_frame.dimen
    assert(frame.y + frame.h <= kb.dimen.y, "Keyboard covers editor")
    return rect(frame) .. "/" .. rect(kb.dimen)
end

local function save(edit)
    return tap(edit.button_table.buttons_layout[1][3])
end

local directory = assert(os.getenv("KINDLE_ACCEPT_DIR")) .. "/notes/"
local controls = {
    top = top,
    rect = rect,
    tap = tap,
    key = key,
    row = row,
    editor = editor,
    keyboard = keyboard,
    save = save,
}
local editNotes = dofile(directory .. "editor.lua")(controls)
local pdfControls = dofile(directory .. "pdf-controls.lua")
local failure = dofile(directory .. "pdf-failure.lua")(controls, pdfControls)
local pdfCases = dofile(directory .. "pdf-ranges.lua")(controls, pdfControls, failure)

local function preview(reader, probe, finish, guarded, repair)
    reader.highlight:showHighlightNoteOrDialog(1)
    local nav = top()
    local mode = Screen:getRotationMode()
    local trace = tap(key(nav,"view_note_page"))
    local view = assert(nav._book_passage)
    local request = assert(view.requests and view.requests.pending or view.page_request)
    local queued = assert(reader.thumbnail.thumbnails_requests[request])
    local late = assert(queued[1].when_generated_callback)
    reader.thumbnail:ensureTileGeneration()
    assert(reader.thumbnail.req_in_progress.batch_id == request and not view.image and top() == view)
    probe("notes.view-and-bookmarks/note-full-passage-and-source-menu","note-preview-loading",trace .. "/" .. view.page)
    UI:broadcastEvent(Event:new("SetRotationMode",(mode+1)%4))
    local cancelledDeadline = time.now() + time.s(15)
    local function rotated()
        guarded(function()
            assert(Screen:getRotationMode() ~= mode and not UI:isWidgetShown(view) and not nav._book_passage)
            assert(not reader.thumbnail.thumbnails_requests[request] and not view.image)
            -- A cancelled child process may still populate the thumbnail cache.
            -- Let it exit before the second rotation invalidates the old layout.
            if reader.thumbnail.req_in_progress then
                assert(time.now() < cancelledDeadline,"Cancelled thumbnail did not finish")
                return UI:scheduleIn(0.1, rotated)
            end
            probe("notes.view-and-bookmarks/note-full-passage-and-source-menu","note-preview-rotated",rect(Screen:getSize()))
            if UI:isWidgetShown(nav) then nav:onClose() end
            UI:broadcastEvent(Event:new("SetRotationMode",mode))
            UI:tickAfterNext(function() guarded(function()
                assert(Screen:getRotationMode() == mode)
                reader.highlight:showHighlightNoteOrDialog(1)
                local owner = top()
                tap(key(owner,"view_note_page"))
                local current = assert(owner._book_passage)
                late(setmetatable({}, {__index = function() error("Read stale tile") end}),request,true)
                assert(top() == current and not view.image)
                local deadline = time.now() + time.s(15)
                local function ready()
                    guarded(function()
                        if not current.image then
                            assert(time.now() < deadline,"Thumbnail timeout")
                            return UI:scheduleIn(0.1, ready)
                        end
                        assert(current.page == reader.document:getPageFromXPointer(reader.annotation.annotations[1].pos0))
                        probe("notes.view-and-bookmarks/note-full-passage-and-source-menu","note-preview-rendered",tostring(current.page))
                        local close = tap(current.close_button)
                        assert(top() == owner and not owner._book_passage)
                        probe("notes.view-and-bookmarks/note-full-passage-and-source-menu","note-preview-back",close)
                        tap(owner.titlebar.left_button)
                        tap(top():getButtonById("remove_book_note"))
                        local removed = tap(top().movable[1][1][3].buttons_layout[1][2])
                        assert(top() == reader and #reader.annotation.annotations == 1 and reader.annotation.annotations[1].note == "B")
                        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation","note-removed",removed)
                        reader.bookmark:showBookmarkDetails(1)
                        local confirm = tap(row(top(),3,1))
                        assert(top().text == "Remove this note?")
                        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation","bookmark-remove",confirm)
                        removed = tap(top().movable[1][1][3].buttons_layout[1][2])
                        assert(top() == reader and #reader.annotation.annotations == 0)
                        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation","bookmark-removed",removed)
                        pdfCases(reader,probe,guarded,finish, repair)
                    end)
                end
                ready()
            end) end)
        end)
    end
    UI:tickAfterNext(rotated)
end

return function(reader, point, probe, finish, repair)
    local function guarded(action)
        local ok, err = xpcall(action, debug.traceback)
        if not ok then finish(false,err) end
    end
    editNotes(reader, point, probe)
    -- Go to bookmark paints a temporary marker directly to the screen.
    -- Observe it on its own page and wait for removal before rotating.
    local deadline = time.now() + time.s(10)
    local marked = false
    local function checkMarker()
        guarded(function()
            local rolling = reader.rolling
            assert(time.now() < deadline and top() == reader)
            if rolling.unmark_func and not marked then
                local marker = assert(rolling.mark_orig_content_bb)
                probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation","bookmark-marker",
                    marker:getWidth() .. "x" .. marker:getHeight())
                marked = true
            end
            if rolling.mark_func or rolling.unmark_func then
                return UI:scheduleIn(0.1,checkMarker)
            end
            assert(marked and not rolling.mark_orig_content_bb)
            preview(reader,probe,finish,guarded, repair)
        end)
    end
    UI:scheduleIn(0.1,checkMarker)
end
