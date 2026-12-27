local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local NetworkMgr = require("ui/network/manager")

local session, showMarch = ...
local assertCaption = session.cards.assertCaption
local findCard = session.cards.findCard
local openSaved = session.cards.openSaved
local endTest = session.endTest
local dismiss = session.gestures.dismiss
local replaceQuery = session.gestures.replaceQuery
local shot = session.gestures.shot
local top = session.gestures.top
local registerCard = session.header.registerCard
local add = session.lookup.add
local bookLookup = session.lookup.bookLookup
local waitForLookup = session.lookup.waitForLookup
local notes = session.notes
local output = session.output
local reader = session.reader
local acceptNewCard = session.save.acceptNewCard
local rejectWrite = session.save.rejectWrite
local screen = session.screen

return function(root, child, selection)
    local assistant = reader.koassistant
    assistant.settings:saveSetting("dictionary_popup_actions", { "dictionary" })
    local response = "To move or travel to another place.\n\nExample: We go home together."
    local function requestAnswer()
        local ai = assert(child.button_table:getButtonById("koa_dictionary_dictionary"), "No Dict AI button")
        local complete
        local restore = replaceQuery(function(_, config, callback)
            assert(not config.features.selection_data or not config.features.selection_data.text
                or config.features.selection_data.text == "go", "Dict AI queried the book's original word")
            complete = callback
        end)
        local defer, online = NetworkMgr.willRerunWhenOnline, NetworkMgr.runWhenOnline
        NetworkMgr.willRerunWhenOnline = function() return false end
        NetworkMgr.runWhenOnline = function(_, run) run() end
        local ok, err = pcall(ai.callback)
        NetworkMgr.willRerunWhenOnline, NetworkMgr.runWhenOnline = defer, online
        restore()
        assert(ok, err)
        return assert(complete, "Dict AI did not query the nested entry")
    end
    local function requestTranslation(viewer, query)
        UIManager:forceRePaint()
        local area = viewer.scroll_text_w.dimen
        viewer:showTextSelectionPopup(query, Geom:new{ x = area.x + 40, y = area.y + 20 })
        local translate = assert(assert(viewer._text_selection_popup):getButtonById("translate_selection"), "No Translate button")
        local complete
        local restore = replaceQuery(function(messages, config, callback)
            assert(messages[#messages].content:find(query, 1, true))
            assert(not config.features.selection_data, "Translate reused the original book selection in the request")
            complete = callback
        end)
        local defer, online = NetworkMgr.willRerunWhenOnline, NetworkMgr.runWhenOnline
        NetworkMgr.willRerunWhenOnline = function() return false end
        NetworkMgr.runWhenOnline = function(_, run) run() end
        local ok, err = pcall(translate.callback)
        NetworkMgr.willRerunWhenOnline, NetworkMgr.runWhenOnline = defer, online
        restore()
        assert(ok, err)
        return assert(complete, "Dict AI selection did not reach Translate")
    end
    requestAnswer()(true, response)
    UIManager:forceRePaint()
    local result = top()
    assert(result.original_highlighted_text == "go" and result:isDefinitionView())
    result.button_table:getButtonById("vocab_add").callback()
    local choice = top()
    rejectWrite(choice, "INSERT", assert(choice.button_table:getButtonById("add_new_card")))
    acceptNewCard()
    if top() ~= result then UIManager:close(top()) end
    local cards = notes.getCards("went")
    local saved
    for _, item in ipairs(cards) do
        if item.definition_kind == "ai" then saved = item end
    end
    assert(saved and saved.definition_word == "go" and saved.note == response
        and notes.resolveSource(saved, reader) == selection.pos0, "Dict AI lost the original book selection")
    local ai_card = findCard(openSaved("went", result), "To move or travel to another place.")
    assert(ai_card.navigation.count == 3 and ai_card._kindle_dialog_owner == result)
    assertCaption(ai_card, "Example: We go home together.", "Definition source: Dict AI ·", "go")
    shot(output, "went-dict-ai-card")
    registerCard(ai_card, "went-dict-ai-card")
    local ai_frame = ai_card.frame.dimen:copy()
    ai_card:onClose()
    assert(top() == result)
    result:openVocabularyCards()
    local long_card = findCard(top(), "A long reference article")
    assert(long_card.scroll_text_w.v_scroll_bar)
    shot(output, "went-dict-ai-long-card")
    registerCard(long_card, "went-dict-ai-long-card")
    assert(long_card.frame.dimen.y == ai_frame.y, "Dict AI should keep its preview position")
    assert(long_card.frame.dimen.h > ai_frame.h, "Dict AI should exercise cards of different heights")
    long_card:onClose()
    assert(top() == result)
    local area = result.scroll_text_w.dimen
    local point = Geom:new{ x = area.x + 40, y = area.y + 20 }
    result:showTextSelectionPopup("To move or travel to another place.", point)
    local selection_menu = assert(result._text_selection_popup)
    selection_menu:getButtonById("save_definition").callback()
    acceptNewCard()
    dismiss("Definition saved to Vocabulary.")
    local ai_selected
    for _, item in ipairs(notes.getCards("went")) do
        if item.note == "To move or travel to another place." then ai_selected = item end
    end
    assert(ai_selected and ai_selected.definition_kind == "ai" and ai_selected.definition_word == "go"
        and notes.resolveSource(ai_selected, reader) == selection.pos0)
    result:showTextSelectionPopup("travel", point)
    local lookup = assert(result._text_selection_popup):getButtonById("lookup_selection")
    lookup.callback()
    waitForLookup(child, "travel", function(nested)
        add(nested)
        local travel
        for _, item in ipairs(notes.getCards("went")) do
            if item.definition_word == "travel" then travel = item end
        end
        assert(travel and travel.definition_kind == "dictionary" and travel.note == "To make a trip or journey."
            and notes.resolveSource(travel, reader) == selection.pos0 and not notes.hasWord("travel"))
        local latest = findCard(openSaved("went", nested), "To make a trip or journey.")
        assertCaption(latest, "To make a trip or journey.", "Definition source: Dictionary ·", "travel")
        shot(output, "went-dict-ai-to-dictionary-card")
        latest:onClose()
        assert(top() == nested)
        nested:onClose()
        local translated = "A local translated phrase."
        requestTranslation(result, "travel")(true, translated)
        local translation = top()
        assert(translation ~= result and translation.translate_view and not translation:isDefinitionView()
            and translation.original_highlighted_text == "travel" and translation:getVocabularyWord() == "went"
            and UIManager:isWidgetShown(result), "Translate lost the dictionary parent or word")
        shot(output, "went-dict-ai-to-translate")
        local text_area = translation.scroll_text_w.dimen
        translation:showTextSelectionPopup(translated, Geom:new{ x = text_area.x + 40, y = text_area.y + 20 })
        assert(translation._text_selection_popup):getButtonById("save_definition").callback()
        acceptNewCard()
        dismiss("Definition saved to Vocabulary.")
        local saved_translation
        for _, item in ipairs(notes.getCards("went")) do
            if item.note == translated then saved_translation = item end
        end
        assert(saved_translation and saved_translation.definition_kind == "ai_translation"
            and saved_translation.definition_word == "travel"
            and notes.resolveSource(saved_translation, reader) == selection.pos0 and not notes.hasWord("travel"),
            "Translation did not save the selected fragment against the original book location")
        assert(top() == translation)
        translation:onClose()
        assert(top() == result and _G.ActiveChatViewer == result, "Closing Translate lost the same Dict AI result")
        requestTranslation(result, "travel")(true, translated)
        local parent_translation = top()
        requestTranslation(parent_translation, "translated")(true, "A second translation.")
        local child_translation = top()
        assert(child_translation._vocabulary_parent == parent_translation and UIManager:isWidgetShown(parent_translation))
        parent_translation:onClose()
        assert(not UIManager:isWidgetShown(child_translation) and top() == result and _G.ActiveChatViewer == result,
            "Closing a Translate window left its descendant open or lost the Dict AI result")
        result.button_table:getButtonById("open_in_chat").callback()
        local chat = assert(_G.ActiveChatViewer)
        assert(chat ~= result and chat._vocabulary_parent == child)
        local followup = "An example of go in an AI follow-up."
        local asked
        local restore_followup = replaceQuery(function(messages, _, callback)
            asked = messages[#messages].content
            callback(true, followup)
        end)
        local ok_followup, err_followup = pcall(chat.onAskQuestion, chat, "Give another example.")
        restore_followup()
        assert(ok_followup, err_followup)
        assert(asked and asked:find("Give another example.", 1, true))
        local replied = assert(_G.ActiveChatViewer)
        assert(replied ~= chat and replied._vocabulary_parent == child)
        UIManager:forceRePaint()
        local text_area = replied.scroll_text_w.dimen
        replied:showTextSelectionPopup(followup, Geom:new{ x = text_area.x + 40, y = text_area.y + 20 })
        assert(replied._text_selection_popup):getButtonById("save_definition").callback()
        acceptNewCard()
        dismiss("Definition saved to Vocabulary.")
        local saved_followup
        for _, item in ipairs(notes.getCards("went")) do
            if item.note == followup then saved_followup = item end
        end
        assert(saved_followup and saved_followup.definition_kind == "ai" and saved_followup.definition_word == "go"
            and notes.resolveSource(saved_followup, reader) == selection.pos0, "The AI follow-up lost its book source")
        replied:onClose()
        assert(top() == child, "Closing AI follow-up did not return to the same dictionary article")
        requestAnswer()(true, response)
        local owner = assert(_G.ActiveChatViewer)
        local pending_translation = requestTranslation(owner, "travel")
        owner:onClose()
        pending_translation(true, translated)
        assert(top() == child and not _G.ActiveChatViewer, "A delayed translation reopened a closed Dict AI result")
        requestAnswer()(true, response)
        local before_resize = assert(_G.ActiveChatViewer)
        requestTranslation(before_resize, "travel")(true, translated)
        local translation_before_resize = top()
        UIManager:broadcastEvent(Event:new("ScreenResize", screen:getSize()))
        UIManager:scheduleIn(0.4, function()
            local ok, err = xpcall(function()
                local resized = top()
                assert(resized ~= translation_before_resize and resized.translate_view
                    and resized._vocabulary_parent == before_resize and UIManager:isWidgetShown(before_resize),
                    "Resizing Translate lost its Dict AI parent")
                resized:onClose()
                assert(top() == before_resize and _G.ActiveChatViewer == before_resize)
            end, debug.traceback)
            if not ok then endTest(false, err); return end
            UIManager:scheduleIn(0.4, function()
                local settled, failure = xpcall(function()
                    local resized_parent = top()
                    assert(resized_parent ~= before_resize and resized_parent._message_history == before_resize._message_history
                        and resized_parent:isDefinitionView() and resized_parent:getVocabularyWord() == "went"
                        and _G.ActiveChatViewer == resized_parent, "Dict AI did not resize when visible again")
                    resized_parent:onClose()
                    local delayed = requestAnswer()
                    child:onClose()
                    delayed(true, response)
                    assert(top() == root and not _G.ActiveChatViewer, "A delayed AI response reopened a closed lookup")
                    root:onClose()
                    bookLookup("march", showMarch)
                end, debug.traceback)
                if not settled then endTest(false, failure) end
            end)
        end)
    end)
end
