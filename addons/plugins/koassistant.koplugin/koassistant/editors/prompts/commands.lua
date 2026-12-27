local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local ActionData = require("koassistant.editors.prompts.action_data")

local Commands = {}

-- Duplicate an action and save immediately as a new custom action
function Commands:duplicateAction(action)
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{
            text = _("Action service not available."),
        })
        return
    end

    -- Get duplicate data from action service
    local duplicate = self.plugin.action_service:createDuplicateAction(action)

    local action_data = ActionData.duplicate(duplicate)

    -- Save immediately as a new custom action (will have star icon as source = "ui")
    self.plugin.action_service:addUserAction(action_data)

    -- Show success notification
    UIManager:show(InfoMessage:new{
        text = T(_("Created: %1"), duplicate.text),
        timeout = 2,
    })

    -- Refresh in-place (preserves current page)
    self:refreshMenu()
end

function Commands:addPrompt(state)
    local service = self.plugin.action_service
    if service then
        local new_action_id = service:addUserAction(ActionData.fromState(state))

        -- Add to highlight menu if requested (only for highlight-compatible contexts)
        local added_to_highlight_menu = false
        if state.add_to_highlight_menu and self:contextIncludesHighlight(state.context) then
            service:addToHighlightMenu(new_action_id)
            added_to_highlight_menu = true
        end

        -- Add to dictionary popup if requested (only for highlight-compatible contexts)
        if state.add_to_dictionary_popup and self:contextIncludesHighlight(state.context) then
            service:addToDictionaryPopup(new_action_id)
        end

        local msg = _("Action added successfully")
        if added_to_highlight_menu then
            msg = msg .. "\n" .. _("Restart KOReader for highlight menu changes to apply.")
        end
        UIManager:show(InfoMessage:new{
            text = msg,
        })
    end
end

function Commands:updatePrompt(existing_prompt, state)
    local service = self.plugin.action_service
    if service then
        if existing_prompt.source == "ui" then
            local prompt_data = ActionData.fromState(state)

            if service:updateUserAction(existing_prompt.id, prompt_data) then
                UIManager:show(InfoMessage:new{
                    text = _("Action updated successfully"),
                })
            end
        elseif existing_prompt.source == "config" then
            -- Prompts from custom_actions.lua cannot be edited via UI
            UIManager:show(InfoMessage:new{
                text = _("This action is defined in custom_actions.lua.\nPlease edit that file directly to modify it."),
            })
        end
    end
end

function Commands:deletePrompt(prompt)
    local service = self.plugin.action_service
    if service and prompt.source == "ui" and service:deleteUserAction(prompt.id) then
        UIManager:show(InfoMessage:new{
            text = _("Action deleted successfully"),
        })
    end
end

return Commands
