local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local SystemPrompts = require("prompts/system_prompts")
local Dialogs = require("koassistant.editors.profiles.dialogs")

local BehaviorEditor = {}

-- Show behavior editor dialog
-- @param behavior: Existing behavior to edit (nil for new)
-- @param template_text: Optional text to pre-fill (for "Use as Template")
-- @param template_name: Optional name to pre-fill
function BehaviorEditor:showBehaviorEditor(behavior, template_text, template_name)
    local is_new = (behavior == nil)
    local initial_name = behavior and behavior.name or template_name or ""
    local initial_text = behavior and behavior.text or template_text or ""

    Dialogs.name(self, {
        title = is_new and _("New Behavior - Name") or _("Edit Behavior - Name"),
        input = initial_name,
        input_hint = _("Enter behavior name..."),
        description = _("Give this behavior a descriptive name."),
        reopen = function(content, name)
            self:showBehaviorEditor(behavior, content, name)
        end,
        next = function(name)
            self:showBehaviorTextEditor(behavior, name, initial_text)
        end,
    })
end

-- Step 2: Full-screen text editor for behavior content
function BehaviorEditor:showBehaviorTextEditor(behavior, name, initial_text)
    local is_new = (behavior == nil)
    Dialogs.content(self, {
        name = name,
        is_new = is_new,
        title = is_new and _("New Behavior - Content") or _("Edit Behavior - Content"),
        input = initial_text,
        input_hint = _("Enter behavior instructions for the AI..."),
        description = T(_("Name: %1\n\nDefine how the AI should behave. This text is sent as part of the system prompt."), name),
        empty_message = function()
            return _("Please enter behavior content")
        end,
        load = function(callback)
            self:showBuiltinTemplateSelector(callback)
        end,
        save = function(text)
            if is_new then
                self:addCustomBehavior(name, text)
            else
                self:updateCustomBehavior(behavior.id, name, text)
            end
        end,
    })
end

-- Show built-in template selector (only built-in behaviors)
function BehaviorEditor:showBuiltinTemplateSelector(callback)
    local all_behaviors = SystemPrompts.getSortedBehaviors(nil)
    local buttons = {}

    for _idx, behavior in ipairs(all_behaviors) do
        if behavior.source == "builtin" then
            local tokens = behavior.text and math.floor(#behavior.text / 4) or 0
            table.insert(buttons, {
                {
                    text = string.format("%s (~%d tokens)", behavior.name, tokens),
                    callback = function()
                        UIManager:close(self.builtin_template_dialog)
                        callback(behavior.text)
                    end,
                },
            })
        end
    end

    -- Add cancel button
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.builtin_template_dialog)
            end,
        },
    })

    self.builtin_template_dialog = ButtonDialog:new{
        title = _("Load Built-in Behavior"),
        buttons = buttons,
    }

    UIManager:show(self.builtin_template_dialog)
end

-- Show template selector dialog
function BehaviorEditor:showTemplateSelector(callback)
    local custom_behaviors = self:getCustomBehaviors()
    local all_behaviors = SystemPrompts.getSortedBehaviors(custom_behaviors)

    local buttons = {}

    -- "Start blank" option
    table.insert(buttons, {
        {
            text = _("Start Blank"),
            callback = function()
                UIManager:close(self.template_dialog)
                callback("", nil)
            end,
        },
    })

    -- Add all behaviors as template options
    for _idx, behavior in ipairs(all_behaviors) do
        local source_indicator = ""
        if behavior.source == "folder" then
            source_indicator = " (file)"
        elseif behavior.source == "ui" then
            source_indicator = " (custom)"
        end

        table.insert(buttons, {
            {
                text = behavior.name .. source_indicator,
                callback = function()
                    UIManager:close(self.template_dialog)
                    callback(behavior.text, behavior.name)
                end,
            },
        })
    end

    -- Add cancel button
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.template_dialog)
            end,
        },
    })

    self.template_dialog = ButtonDialog:new{
        title = _("Use as Template"),
        buttons = buttons,
    }

    UIManager:show(self.template_dialog)
end

return BehaviorEditor
