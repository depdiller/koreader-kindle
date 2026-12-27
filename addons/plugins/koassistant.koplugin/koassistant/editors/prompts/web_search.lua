local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")

local WebSearch = {}

-- Web search selector dialog (shared between builtin and custom editors)
-- @param state: Action state being edited (state.enable_web_search: nil/true/false)
-- @param refresh_callback: Callback to refresh the parent dialog
function WebSearch:showWebSearchSelector(state, refresh_callback)
    local options = {
        { value = "global", text = _("Follow global setting"), desc = _("Uses your web search setting from AI Response Settings") },
        { value = true, text = _("Always use web search"), desc = _("Force web search on, even if global setting is off") },
        { value = false, text = _("Never use web search"), desc = _("Force web search off, even if global setting is on") },
    }

    -- Map current state to option value
    local current
    if state.enable_web_search == true then
        current = true
    elseif state.enable_web_search == false then
        current = false
    else
        current = "global"
    end

    local buttons = {}

    for _idx, opt in ipairs(options) do
        local is_selected = current == opt.value
        table.insert(buttons, {
            {
                text = (is_selected and "● " or "○ ") .. opt.text,
                callback = function()
                    -- Convert back to tri-state
                    if opt.value == "global" then
                        state.enable_web_search = nil
                    else
                        state.enable_web_search = opt.value
                    end
                    UIManager:close(self.web_search_dialog)
                    if refresh_callback then
                        refresh_callback()
                    end
                end,
            },
        })
    end

    -- Cancel button
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.web_search_dialog)
                if refresh_callback then
                    refresh_callback()
                end
            end,
        },
    })

    self.web_search_dialog = ButtonDialog:new{
        title = _("Web Search"),
        buttons = buttons,
    }

    UIManager:show(self.web_search_dialog)
end

return WebSearch
