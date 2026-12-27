local UIManager = require("ui/uimanager")
local time = require("ui/time")

local function pendingPageRequest(view)
    return view.requests and view.requests.pending or view.page_request
end

local directory = assert(os.getenv("KINDLE_UI_DIR")) .. "/notes/"
local check_details_lifecycle = dofile(directory .. "details-lifecycle.lua")

return function(session, note, done)
    local reader, highlight, stage, tap = session.reader, session.highlight, session.stage, session.tap
    local find_editor = session.find_editor

    local function check_preview_book_switch()
        assert(UIManager:getTopmostVisibleWidget() == reader)
        assert(reader.annotation.annotations[1].note)
        highlight:showHighlightNoteOrDialog(1)
        local old_note = UIManager:getTopmostVisibleWidget()
        local thumbnail = reader.thumbnail
        local get_thumbnail = rawget(thumbnail, "getPageThumbnail")
        local batch, callback
        thumbnail.getPageThumbnail = function(_, _, _, _, request, complete)
            assert(not batch, "The preview sent multiple requests before switching books")
            batch, callback = request, complete
        end
        local clicked, click_error = xpcall(function()
            tap(assert(old_note.button_table:getButtonById("view_note_page")))
        end, debug.traceback)
        thumbnail.getPageThumbnail = get_thumbnail
        if not clicked then error(click_error, 0) end
        local preview = assert(old_note._book_passage)
        assert(batch and pendingPageRequest(preview) == batch and not preview.image, "No pending preview to cancel")
        local timer = assert(batch.timeout or preview.page_timeout)
        local function timer_count()
            local count = 0
            for _, task in ipairs(UIManager._task_queue) do
                if task.action == timer then count = count + 1 end
            end
            return count
        end
        assert(timer_count() == 1, "The pending preview is missing its deadline")
        local old_path = reader.document.file
        local sibling_path = old_path .. ".preview-sibling.txt"
        local file = assert(io.open(sibling_path, "w"))
        assert(file:write(string.rep("A second book used to check preview cancellation.\n\n", 50)))
        assert(file:close())
        stage("page-preview-switch-pending")

        reader:switchDocument(sibling_path, true, function(opened)
            UIManager:tickAfterNext(function()
                done(xpcall(function()
                    assert(opened ~= reader and opened.document.file == sibling_path
                        and UIManager:getTopmostVisibleWidget() == opened, "The second book did not take ownership")
                    assert(not UIManager:isWidgetShown(old_note) and not UIManager:isWidgetShown(preview)
                        and not old_note._book_passage and not pendingPageRequest(preview) and timer_count() == 0,
                        "Switching books left the old preview or its deadline active")
                    stage("page-preview-switch-before")
                    local late_tile = setmetatable({}, {
                        __index = function() error("A callback read an obsolete tile after switching books") end,
                    })
                    local second_page = opened:getCurrentPage()
                    callback(late_tile, batch, true)
                    assert(UIManager:getTopmostVisibleWidget() == opened and opened:getCurrentPage() == second_page
                        and not preview.image and not pendingPageRequest(preview), "Late tile affected the new reader")
                    stage("page-preview-switch-after")
                    print("Book note preview released on switching documents, including a late tile")
                end, debug.traceback))
            end)
        end)
    end

    -- The page preview uses the same asynchronous ReaderThumbnail renderer as Vocabulary.
    local started, preview_or_error = xpcall(function()
        reader.annotation.annotations[1].note = note.text
        UIManager:forceRePaint()
        tap(assert(note.button_table:getButtonById("view_note_page")))
        return assert(note._book_passage)
    end, debug.traceback)
    if not started then return done(false, preview_or_error) end
    local preview = preview_or_error
    local deadline = time.now() + time.s(12)
    local function await_page()
        if preview.image and not pendingPageRequest(preview) then
            local edited = "Updated through the native Highlight menu."
            local ready, reason = xpcall(function()
                stage("note-viewer-page")
                tap(preview.close_button)
                assert(UIManager:getTopmostVisibleWidget() == note and not note._book_passage)
                stage("note-viewer-page-returned")
                tap(note.titlebar.left_button)
                tap(UIManager:getTopmostVisibleWidget():getButtonById("highlight_menu"))
                tap(assert(note._highlight_menu).buttontable.buttons_layout[1][4])
                local editor = assert(find_editor())
                editor:setInputText(edited, true)
                tap(editor.button_table.buttons_layout[1][3])
                UIManager:forceRePaint()
            end, debug.traceback)
            if not ready then return done(false, reason) end
            UIManager:nextTick(function()
                local finished, finish_error = xpcall(function()
                    assert(UIManager:getTopmostVisibleWidget() == note and note.text == edited,
                        "Saving from Highlight menu did not update the same Book note")
                    tap(note.titlebar.left_button)
                    tap(UIManager:getTopmostVisibleWidget():getButtonById("remove_annotation"))
                    local confirmation = UIManager:getTopmostVisibleWidget()
                    tap(confirmation.movable[1][1][3].buttons_layout[1][2])
                    assert(#reader.annotation.annotations == 0 and not UIManager:isWidgetShown(note)
                        and UIManager:getTopmostVisibleWidget() == reader)
                    session.phase = nil
                    check_details_lifecycle(session)
                    check_preview_book_switch()
                end, debug.traceback)
                if not finished then done(false, finish_error) end
            end)
            return
        end
        if not pendingPageRequest(preview) or time.now() >= deadline then return done(false, "Book note page failed to render") end
        UIManager:scheduleIn(0.05, await_page)
    end
    await_page()
end
