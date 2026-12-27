local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")

local function saveArticle(dict_popup, word, source)
    -- Use the active article, without the lookup hint appended by Dictionary.
    local result = dict_popup.results[dict_popup.dict_index]
    local definition = result and not result.no_result and result.dict ~= "" and result.definition
    if definition and result.is_html then definition = util.htmlToPlainText(definition) end
    definition = definition and util.trim(definition)
    if not definition or definition == "" then
        UIManager:show(Notification:new{ text = _("No dictionary definition to save."), timeout = 2 })
        return
    end
    local save = package.loaded.vocab_selection
    if save then
        save(word, definition, dict_popup.ui, nil, {
            entry = source, owner = dict_popup, success_message = false,
            save_error = _("Unable to add to Vocabulary."),
            definition_kind = "dictionary", definition_word = result.word,
            on_saved = function() dict_popup:refreshVocabularyAction() end,
        })
    end
end

return function(self, dict_popup, buttons)
    if dict_popup.is_wiki or dict_popup.is_wiki_fullpage then return end
    local notes = package.loaded.vocab_notes
    if not notes then return end
    local context = dict_popup.vocabulary_lookup_context
    local source = context and context.entry
    local word = source and source.word or dict_popup.word
    if not word or word == "" then return end

    function dict_popup:refreshVocabularyAction()
        local cards, err = notes.getCards(word)
        if not cards then
            logger.warn("Vocabulary Dictionary: unable to read card status", err)
            return
        end
        self._vocabulary_card_count = #cards
        if self.updateVocabularyStatus then self:updateVocabularyStatus(#cards) end
    end

    function dict_popup:openVocabularyCards()
        notes.openCard(word, self.ui, self)
    end

    dict_popup:refreshVocabularyAction()
    table.insert(buttons, 1, {{
        id = "vocabulary",
        text = _("Add to Vocabulary"),
        font_bold = false,
        callback = function() saveArticle(dict_popup, word, source) end,
        hold_callback = function()
            if dict_popup._vocabulary_card_count and dict_popup._vocabulary_card_count > 0 then
                dict_popup:openVocabularyCards()
            end
        end,
    }})
end
