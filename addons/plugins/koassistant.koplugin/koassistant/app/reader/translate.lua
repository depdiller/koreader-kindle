local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local logger = require("logger")
local Dialogs = require("koassistant_dialogs")

return function(AskGPT, configuration)
  local pageText = require("koassistant.app.reader.page_text")

  -- Translate current page gesture handler
  function AskGPT:onKOAssistantTranslatePage()
    self:translateCurrentPage()
    return true
  end

  function AskGPT:translateCurrentPage()
    if not self.ui or not self.ui.document then
      UIManager:show(InfoMessage:new{
        text = _("No document open"),
        timeout = 2,
      })
      return
    end

    local document = self.ui.document
    local page_text, reason = pageText(self.ui, document)

    if not page_text or page_text == "" then
      UIManager:show(InfoMessage:new{
        text = reason or _("Could not extract text from current page"),
        timeout = 2,
      })
      return
    end

    -- Get translate action
    local Actions = require("prompts/actions")
    local translate_action = Actions.special and Actions.special.translate
    if not translate_action then
      UIManager:show(InfoMessage:new{
        text = _("Translate action not found"),
        timeout = 2,
      })
      return
    end

    -- Build configuration (full view, not compact)
    -- IMPORTANT: Create a proper shallow copy with a NEW features object
    local config_copy = {}
    for k, v in pairs(configuration) do
      config_copy[k] = v
    end
    -- Create NEW features table (don't share reference with global configuration)
    config_copy.features = {}
    for k, v in pairs(configuration.features or {}) do
      config_copy.features[k] = v
    end
    config_copy.context = "highlight"
    -- Clear context flags to ensure highlight context
    config_copy.features.is_general_context = nil
    config_copy.features.is_book_context = nil
    config_copy.features.is_multi_book_context = nil
    -- Explicitly ensure full view (not compact/dictionary)
    config_copy.features.compact_view = false
    config_copy.features.dictionary_view = false
    config_copy.features.minimal_buttons = false
    -- Mark this as full page translate so handlePredefinedPrompt can apply translate_hide_full_page setting
    -- Note: The actual hiding is handled in handlePredefinedPrompt which respects user's translate_hide_highlight_mode
    config_copy.features.is_full_page_translate = true
    -- Clear selection_data - there's no actual user highlight for page translation,
    -- so the "Save to Note" button should be disabled (prevents using stale data from prior highlights)
    config_copy.features.selection_data = nil

    -- Execute translation
    logger.info("KOAssistant: translateCurrentPage calling executeDirectAction with page_text:", page_text and #page_text or "nil/empty")
    Dialogs.executeDirectAction(
      self.ui,
      translate_action,
      page_text,
      config_copy,
      self
    )
  end
end
