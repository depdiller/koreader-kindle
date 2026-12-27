local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")

local ViewMode = {}

-- Get display text for current view mode
function ViewMode:getViewModeDisplayText(state)
    if state.translate_view then
        return _("Translate")
    elseif state.dictionary_view then
        return _("Dictionary")
    elseif state.compact_view then
        return _("Dictionary Compact")
    else
        return _("Standard")
    end
end

-- View mode selector dialog
-- @param state: Action state being edited
-- @param refresh_callback: Callback to refresh the parent dialog after selection
function ViewMode:showViewModeSelector(state, refresh_callback)
    local view_modes = {
        { id = "standard", text = _("Standard"), desc = _("Full dialog with all buttons") },
        { id = "dictionary", text = _("Dictionary"), desc = _("Full-size with dictionary buttons") },
        { id = "compact", text = _("Dictionary Compact"), desc = _("Compact with language buttons") },
        { id = "translate", text = _("Translate"), desc = _("With language switch and original toggle") },
    }

    -- Determine current selection
    local current = "standard"
    if state.translate_view then
        current = "translate"
    elseif state.dictionary_view then
        current = "dictionary"
    elseif state.compact_view then
        current = "compact"
    end

    local buttons = {}

    for _idx, mode in ipairs(view_modes) do
        local prefix = (current == mode.id) and "● " or "○ "
        table.insert(buttons, {
            {
                text = prefix .. mode.text,
                callback = function()
                    UIManager:close(self.view_mode_dialog)
                    -- Reset all view flags
                    state.translate_view = false
                    state.compact_view = false
                    state.dictionary_view = false
                    state.minimal_buttons = false
                    -- Set based on selection
                    if mode.id == "dictionary" then
                        state.dictionary_view = true
                        state.minimal_buttons = true
                    elseif mode.id == "compact" then
                        state.compact_view = true
                        state.minimal_buttons = true
                    elseif mode.id == "translate" then
                        state.translate_view = true
                    end
                    -- Refresh parent dialog
                    if refresh_callback then
                        refresh_callback()
                    end
                end,
            },
        })
    end

    -- Info button
    table.insert(buttons, {
        {
            text = "ⓘ " .. _("Info"),
            callback = function()
                local InfoMessage = require("ui/widget/infomessage")
                UIManager:show(InfoMessage:new{
                    text = _("View modes control how results are displayed:") .. "\n\n" ..
                           "• " .. _("Standard") .. " — " .. _("Full dialog with all response action buttons") .. "\n\n" ..
                           "• " .. _("Dictionary") .. " — " .. _("Full-size dialog with dictionary buttons (language, context, action switcher). Expands to full chat via → Chat button") .. "\n\n" ..
                           "• " .. _("Dictionary Compact") .. " — " .. _("Smaller dialog optimized for quick lookups, with the same dictionary buttons. Expands to Dictionary view") .. "\n\n" ..
                           "• " .. _("Translate") .. " — " .. _("Translation view with language switch button and toggle to show/hide the original text"),
                })
            end,
        },
    })

    -- Cancel button
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.view_mode_dialog)
                -- Restore parent dialog with keyboard
                if refresh_callback then
                    refresh_callback()
                end
            end,
        },
    })

    self.view_mode_dialog = ButtonDialog:new{
        title = _("View Mode"),
        buttons = buttons,
    }

    UIManager:show(self.view_mode_dialog)
end

return ViewMode
