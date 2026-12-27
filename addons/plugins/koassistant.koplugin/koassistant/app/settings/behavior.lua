local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template

return function(AskGPT)
  -- Build dictionary context mode picker menu
  function AskGPT:buildDictionaryContextModeMenu()
    local self_ref = self
    local menu_items = {}

    local modes = {
      { id = "sentence", text = _("Sentence"), help = _("Extract the full sentence containing the word") },
      { id = "paragraph", text = _("Paragraph"), help = _("Include more surrounding context") },
      { id = "characters", text = _("Characters"), help = _("Fixed number of characters before/after") },
      { id = "none", text = _("None"), help = _("Only send the word, no surrounding context") },
    }

    for _i, mode in ipairs(modes) do
      local mode_copy = mode.id
      table.insert(menu_items, {
        text = mode.text,
        help_text = mode.help,
        checked_func = function()
          local f = self_ref.settings:readSetting("features") or {}
          local current = f.dictionary_context_mode or "none"
          return current == mode_copy
        end,
        radio = true,
        callback = function()
          local f = self_ref.settings:readSetting("features") or {}
          f.dictionary_context_mode = mode_copy
          self_ref.settings:saveSetting("features", f)
          self_ref.settings:flush()
          UIManager:show(Notification:new{
            text = T(_("Context: %1"), mode.text),
            timeout = 1.5,
          })
        end,
      })
    end

    return menu_items
  end

  -- Edit custom AI behavior text
  function AskGPT:editCustomAIBehavior()
    local self_ref = self
    local features = self.settings:readSetting("features") or {}
    local current_text = features.custom_ai_behavior or ""

    local InputDialog = require("ui/widget/inputdialog")
    local input_dialog
    input_dialog = InputDialog:new{
      title = _("Custom AI Behavior"),
      input = current_text,
      input_hint = _("Enter custom AI behavior instructions..."),
      description = _("Define how the AI should behave. This replaces the built-in Minimal/Full behavior when 'Custom' is selected.\n\nTip: Start with the Full behavior as a template."),
      input_type = "text",
      allow_newline = true,
      cursor_at_end = false,
      fullscreen = true,
      buttons = {
        {
          {
            text = _("Cancel"),
            id = "close",
            callback = function()
              UIManager:close(input_dialog)
            end,
          },
          {
            text = _("Load Full"),
            callback = function()
              local SystemPrompts = require("prompts.system_prompts")
              local full_text = SystemPrompts.getBehavior("full") or ""
              input_dialog:setInputText(full_text)
            end,
          },
          {
            text = _("Save"),
            is_enter_default = true,
            callback = function()
              local new_text = input_dialog:getInputText()
              local f = self_ref.settings:readSetting("features") or {}
              f.custom_ai_behavior = new_text
              self_ref.settings:saveSetting("features", f)
              self_ref.settings:flush()
              UIManager:close(input_dialog)
            end,
          },
        },
      },
    }
    UIManager:show(input_dialog)
    input_dialog:onShowKeyboard()
  end

  -- Show behavior manager UI
  function AskGPT:showBehaviorManager()
    local BehaviorManager = require("koassistant_ui.behavior_manager")
    local manager = BehaviorManager:new(self)
    manager:show()
  end

  -- Show domain manager UI
  function AskGPT:showDomainManager()
    local DomainManager = require("koassistant_ui.domain_manager")
    local manager = DomainManager:new(self)
    manager:show()
  end
end
