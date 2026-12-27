local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Actions = require("prompts/actions")
local ActionService = require("action_service")

local DetailToggles = {}

function DetailToggles.append(self, prompt, buttons)
    -- Collect menu/toggle buttons, then pair them 2 per row to save space
    local toggle_buttons = {}
    local is_highlight_context = self:contextIncludesHighlight(prompt.context)
    local requires_input = prompt.id == "ask" or (prompt.prompt and prompt.prompt:find("{user_input}"))

    -- Highlight menu toggle
    if is_highlight_context and not requires_input and self.plugin.action_service then
        local in_menu = self.plugin.action_service:isInHighlightMenu(prompt.id)
        table.insert(toggle_buttons, {
            text = in_menu and _("✓ Highlight Menu") or _("+ Highlight Menu"),
            callback = function()
                local now_in_menu = self.plugin.action_service:toggleHighlightMenuAction(prompt.id)
                UIManager:close(self.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = now_in_menu
                        and _("Added to highlight menu.\nRestart KOReader to apply.")
                        or _("Removed from highlight menu.\nRestart KOReader to apply."),
                    timeout = 3,
                })
            end,
        })
    end

    -- Dictionary popup toggle
    if is_highlight_context and not requires_input and self.plugin.action_service then
        local in_popup = self.plugin.action_service:isInDictionaryPopup(prompt.id)
        table.insert(toggle_buttons, {
            text = in_popup and _("✓ Dict. Popup") or _("+ Dict. Popup"),
            callback = function()
                local now_in_popup = self.plugin.action_service:toggleDictionaryPopupAction(prompt.id)
                UIManager:close(self.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = now_in_popup and _("Removed from dictionary popup.") or _("Added to dictionary popup."),
                    timeout = 2,
                })
            end,
        })
    end

    -- Quick Actions toggle (book context only)
    if prompt.context == "book" and prompt.enabled and self.plugin.action_service then
        local in_quick_actions = self.plugin.action_service:isInQuickActions(prompt.id)
        table.insert(toggle_buttons, {
            text = in_quick_actions and _("✓ Quick Actions") or _("+ Quick Actions"),
            callback = function()
                local self_ref = self
                self.plugin.action_service:toggleQuickAction(prompt.id)
                UIManager:close(self_ref.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = in_quick_actions
                        and _("Removed from Quick Actions.")
                        or _("Added to Quick Actions."),
                    timeout = 2,
                })
                self_ref:refreshMenu()
            end,
        })
    end

    -- Input Dialog toggle (book and highlight contexts)
    if self.plugin.action_service then
        local input_ctx = ActionService.getInputContextForAction(prompt)
        if input_ctx and prompt.enabled then
            local in_input = self.plugin.action_service:isInInput(input_ctx, prompt.id)
            table.insert(toggle_buttons, {
                text = in_input and _("✓ Input Dialog") or _("+ Input Dialog"),
                callback = function()
                    local self_ref = self
                    self.plugin.action_service:toggleInputAction(input_ctx, prompt.id)
                    UIManager:close(self_ref.details_dialog)
                    UIManager:show(InfoMessage:new{
                        text = in_input
                            and _("Removed from input dialog.")
                            or _("Added to input dialog."),
                        timeout = 2,
                    })
                    self_ref:refreshMenu()
                end,
            })
        end
    end

    -- General Input toggle (general context only)
    if prompt.context == "general" and prompt.enabled and self.plugin.action_service then
        local in_general_menu = self.plugin.action_service:isInGeneralMenu(prompt.id)
        table.insert(toggle_buttons, {
            text = in_general_menu and _("✓ General Input") or _("+ General Input"),
            callback = function()
                local self_ref = self
                self.plugin.action_service:toggleGeneralMenuAction(prompt.id)
                UIManager:close(self_ref.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = in_general_menu
                        and _("Removed from general input dialog.")
                        or _("Added to general input dialog."),
                    timeout = 2,
                })
                self_ref:refreshMenu()
            end,
        })
    end

    -- File Browser toggle (book-context, non-reading actions)
    local is_book_eligible = self:contextIncludesBook(prompt.context)
    if is_book_eligible and prompt.enabled and not Actions.requiresOpenBook(prompt) and self.plugin.action_service then
        local in_file_browser = self.plugin.action_service:isInFileBrowser(prompt.id)
        table.insert(toggle_buttons, {
            text = in_file_browser and _("✓ File Browser") or _("+ File Browser"),
            callback = function()
                local self_ref = self
                self.plugin.action_service:toggleFileBrowserAction(prompt.id)
                UIManager:close(self_ref.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = in_file_browser
                        and _("Removed from file browser.")
                        or _("Added to file browser."),
                    timeout = 2,
                })
                self_ref:refreshMenu()
            end,
        })
    end

    -- Gesture menu toggle (last among feature toggles)
    if self:isGestureCompatibleContext(prompt.context) and prompt.enabled then
        local in_gesture = self:isGestureEnabled(prompt)
        table.insert(toggle_buttons, {
            text = in_gesture and _("✓ Gesture Menu") or _("+ Gesture Menu"),
            callback = function()
                local self_ref = self
                self_ref:setGestureEnabled(prompt, not in_gesture)
                UIManager:close(self_ref.details_dialog)
                UIManager:show(InfoMessage:new{
                    text = in_gesture
                        and _("Removed from gesture menu.\nRestart KOReader to apply.")
                        or _("Added to gesture menu.\nRestart KOReader to apply."),
                    timeout = 3,
                })
                self_ref:refreshMenu()
            end,
        })
    end

    -- Pair toggle buttons into rows of 2
    for i = 1, #toggle_buttons, 2 do
        if toggle_buttons[i + 1] then
            table.insert(buttons, { toggle_buttons[i], toggle_buttons[i + 1] })
        else
            table.insert(buttons, { toggle_buttons[i] })
        end
    end
end

return DetailToggles
