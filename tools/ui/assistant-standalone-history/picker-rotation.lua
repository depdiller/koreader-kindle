local session = ...
local Event = session.Event
local PathChooser = session.PathChooser
local UIManager = session.UIManager
local top = session.top
local read = session.read
local listFiles = session.listFiles
local retry_path = session.retry_path
local screen = session.screen
local rotation = session.rotation
local export_dir = session.export_dir
local previous_path = session.previous_path
local record = session.record
local shot = session.shot
local await = session.await
local choose = session.choose
local dismiss = session.dismiss

return function(picker, confirmation, clipboard)
    UIManager:broadcastEvent(Event:new("SetRotationMode", (rotation + 1) % 4))
    local reopened
    await(function()
        for widget in UIManager:topdown_widgets_iter() do
            if getmetatable(widget) == PathChooser and widget ~= picker then
                reopened = widget
                return true
            end
        end
    end, "Export folder picker did not recreate after rotation")
    local size = screen:getSize()
    local new_confirmation = reopened.button_dialog
    local same_path = reopened.path == export_dir
    local new_confirmation_visible = new_confirmation and UIManager:isWidgetShown(new_confirmation) or false
    local old_confirmation_visible = UIManager:isWidgetShown(confirmation)
    record("picker-rotation-size", ("%dx%d"):format(size.w, size.h))
    record("picker-rotation-same-path", same_path)
    record("picker-rotation-reopened-confirmation", new_confirmation_visible)
    record("picker-rotation-old-confirmation-visible", old_confirmation_visible)
    shot("rotated-picker")
    assert(same_path and new_confirmation_visible and not old_confirmation_visible,
        "STANDALONE_HISTORY_PICKER_CONFIRMATION_LOST_ON_ROTATION: expected one current confirmation, observed "
            .. tostring(new_confirmation_visible) .. " new / " .. tostring(old_confirmation_visible) .. " old")
    choose(new_confirmation, "Cancel")
    assert(not reopened._assistant_path_window and top() == reopened)
    record("picker-rotation-direct-close", "cleared")
    reopened:onMenuHold({ path = export_dir })
    UIManager:forceRePaint()
    choose(assert(reopened.button_dialog), "Choose")
    assert(not UIManager:isWidgetShown(reopened) and not reopened._assistant_path_window)
    record("picker-rotation-save-status", dismiss("Saved to:"))
    assert(read(retry_path) == clipboard and read(previous_path) == "Existing standalone export\n")
    record("picker-rotation-files", listFiles(export_dir))
    print("STANDALONE_HISTORY_PICKER_ROTATION_OK")
end
