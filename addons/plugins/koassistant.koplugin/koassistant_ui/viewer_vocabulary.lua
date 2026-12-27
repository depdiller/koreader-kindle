local logger = require("logger")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local _ = require("koassistant_gettext")
local ActionGrid = require("koassistant_ui.action_grid")
local T = require("ffi/util").template

return function(ChatGPTViewer, getLatestResponse)
  function ChatGPTViewer:isDefinitionView()
    return self.minimal_buttons or self.compact_view or self.dictionary_view
  end

  function ChatGPTViewer:getVocabularyWord()
    return self._vocabulary_entry and self._vocabulary_entry.word or self.original_highlighted_text
  end

  function ChatGPTViewer:getVocabularyCards()
    local notes = package.loaded.vocab_notes
    local word = self:getVocabularyWord()
    if not notes or not word or word == "" then return {} end
    local cards, err = notes.getCards(word)
    if not cards then
      logger.warn("KOAssistant: failed to read Vocabulary state", err)
    end
    return cards or {}
  end

  function ChatGPTViewer:openVocabularyCards()
    local notes = package.loaded.vocab_notes
    local word = self:getVocabularyWord()
    if not notes or not word or #self:getVocabularyCards() == 0 then return end
    local ReaderUI = require("apps/reader/readerui")
    if not notes.openCard(word, ReaderUI.instance or self._ui, self) then
      UIManager:show(Notification:new{ text = _("Unable to open Vocabulary card."), timeout = 2 })
    end
  end

  function ChatGPTViewer:refreshVocabularyAction()
    self._vocabulary_card_count = #self:getVocabularyCards()
    if not self.translate_view then return end
    local button = self.button_table and self.button_table:getButtonById("vocab_add")
    local label = self._vocabulary_card_count > 0 and _("View card") or _("Add to Vocabulary")
    if button and button.text ~= label then
      button:setText(label, button.width)
      UIManager:setDirty(self, "ui", button.dimen)
    end
  end

  function ChatGPTViewer:getVocabularyAction()
    local word = self:getVocabularyWord()
    local response = getLatestResponse(self._message_history or self.original_history)
    self._vocabulary_card_count = #self:getVocabularyCards()
    local view_translation = self.translate_view and self._vocabulary_card_count > 0
    local add_label, view_label = _("Add to Vocabulary"), _("View card")
    return {
      text = view_translation and view_label or add_label,
      min_width = math.max(ActionGrid.labelWidth(add_label), ActionGrid.labelWidth(view_label)),
      id = "vocab_add",
      enabled = not not (package.loaded.vocab_notes and word and word ~= ""
        and (view_translation or (package.loaded.vocab_selection and response:find("%S")))),
      callback = function()
        if self.translate_view and #self:getVocabularyCards() > 0 then
          self:openVocabularyCards()
        else
          self:activateVocabularyCard()
        end
      end,
      hold_callback = function() self:openVocabularyCards() end,
    }
  end

  function ChatGPTViewer:activateVocabularyCard()
    if not UIManager:isWidgetShown(self) then return end
    local notes = package.loaded.vocab_notes
    local word = self:getVocabularyWord()
    if not notes or not word or word == "" then return end
    local response = getLatestResponse(self._message_history or self.original_history)
    if not response:find("%S") then return end
    local entry = {}
    for key, value in pairs(self._vocabulary_entry or {}) do entry[key] = value end
    entry.word = word
    entry.note = response
    entry.definition_kind = self.translate_view and "ai_translation" or "ai"
    entry.definition_word = self.original_highlighted_text
    local save = package.loaded.vocab_selection
    if save then
      local ReaderUI = require("apps/reader/readerui")
      save(word, response, ReaderUI.instance or self._ui, nil, {
        entry = entry, owner = self, on_saved = function() self:refreshVocabularyAction() end,
        success_message = T(_("Added '%1' to vocabulary"), word),
      })
      return
    end
    UIManager:show(Notification:new{ text = _("Vocabulary is unavailable."), timeout = 2 })
  end
end
