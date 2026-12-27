local session = ...
local Event = session.Event
local UIManager = session.UIManager
local top = session.top
local tap = session.tap
local Browser = session.Browser
local rotation = session.rotation
local draft = session.draft
local record = session.record
local shot = session.shot
local await = session.await
local letViewerScroll = session.letViewerScroll

return function(viewer, reply)
    local cursor = 8
    reply._input_widget:moveCursorToCharPos(cursor)
    assert(reply:isKeyboardVisible())
    local function rotate(current, mode)
        UIManager:broadcastEvent(Event:new("SetRotationMode", mode))
        await(function()
            return Browser.current_chat_viewer and Browser.current_chat_viewer ~= current
        end, "History Viewer did not recreate after rotation")
        letViewerScroll()
        return Browser.current_chat_viewer
    end
    local recreated = rotate(viewer, (rotation + 1) % 4)
    local reopened = recreated._reply_dialog ~= nil
    local actual = reopened and recreated._reply_dialog:getInputText() or recreated.reply_draft
    local moved_cursor = reopened and recreated._reply_dialog._input_widget.charpos
    local keyboard = reopened and recreated._reply_dialog:isKeyboardVisible()
    record("draft-rotation-reopened", reopened)
    record("draft-rotation-text", actual or "<missing>")
    record("draft-rotation-cursor", moved_cursor or "<missing>")
    record("draft-rotation-keyboard", not not keyboard)
    shot("rotated-draft")
    assert(reopened and actual == draft and moved_cursor == cursor and keyboard,
        "STANDALONE_HISTORY_DRAFT_LOST_ON_ROTATION: expected open reply with " .. draft
            .. ", observed " .. tostring(reopened) .. " / " .. tostring(actual))
    reply = recreated._reply_dialog
    tap(assert(reply.button_table:getButtonById("attached_passage")))
    local overlay = assert(reply._assistant_overlay)
    assert(not reply:isKeyboardVisible() and UIManager:isWidgetShown(overlay))
    recreated = rotate(recreated, rotation)
    reply = assert(recreated._reply_dialog, "Reply vanished while its passage was open")
    local new_overlay = assert(reply._assistant_overlay, "Passage vanished after rotating the reply")
    assert(new_overlay ~= overlay and top() == new_overlay and not UIManager:isWidgetShown(overlay))
    assert(not reply:isKeyboardVisible() and reply:getInputText() == draft
        and reply._input_widget.charpos == cursor)
    tap(assert(new_overlay.button_table:getButtonById("close")))
    assert(UIManager:isWidgetShown(reply) and not reply._assistant_overlay and reply:isKeyboardVisible())
    record("draft-rotation-overlay", "restored")
    print("STANDALONE_HISTORY_DRAFT_ROTATION_OK")
end
