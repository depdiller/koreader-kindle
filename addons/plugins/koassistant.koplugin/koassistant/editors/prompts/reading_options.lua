local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local Sharing = require("koassistant.editors.prompts.sharing")

local ReadingOptions = {}

local function notify(reason)
    local text, timeout
    if reason == "locked" then
        text = _("Highlights are always on when annotations are enabled.")
        timeout = 3
    elseif reason == "text_permission" then
        text = _("Text extraction enabled. Note: Enable in Settings → Advanced first.")
    elseif reason == "text_enabled" then
        text = _("Text extraction enabled for this action.")
        timeout = 2
    elseif reason == "highlights_permission" then
        text = _("Highlight use enabled. Note: Enable in Settings → Privacy & Data first.")
    elseif reason == "annotations_permission" then
        text = _("Annotation use enabled. Note: Enable in Settings → Privacy & Data first.")
    elseif reason == "notebook_permission" then
        text = _("Notebook use enabled. Note: Enable in Settings → Privacy & Data first.")
    elseif reason == "notebook_enabled" then
        text = _("Notebook use enabled for this action.")
        timeout = 2
    else
        return
    end
    UIManager:show(Notification:new{ text = text, timeout = timeout or 4 })
end

function ReadingOptions.buttons(manager, state, subject, refresh, capture_name)
    local buttons = {}
    local function add(field, label, locked)
        local checkbox = (locked or state[field]) and "☑ " or "☐ "
        table.insert(buttons, {
            text = checkbox .. label .. (locked and " ←" or ""),
            callback = function()
                if locked then
                    notify("locked")
                    return
                end
                if capture_name then capture_name() end
                if Sharing.toggle(state, field) then
                    local features = manager.plugin.settings:readSetting("features") or {}
                    notify(Sharing.notice(field, features))
                end
                refresh()
            end,
        })
    end

    local wizard = capture_name ~= nil
    if (not wizard or subject.context) and manager:canUseTextExtraction(subject, wizard) then
        add("use_book_text", _("Allow text extraction"))
    end
    if subject.context and manager:canUsePerBookData(subject.context) then
        add("use_highlights", _("Allow highlight use"), state.use_annotations == true)
        add("use_annotations", _("Allow annotation use (notes)"))
        add("use_notebook", _("Allow notebook use"))
    end
    return buttons
end

return ReadingOptions
