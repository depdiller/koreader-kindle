local BD = require("ui/bidi")
local DataStorage = require("datastorage")
local Device = require("device")
local Event = require("ui/event")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")

local baseline = os.getenv("KINDLE_DESIGN_BASELINE") == "1"
local dictionary_source_caption = baseline and "Dictionary" or "Definition source: Dictionary"
local target = require("kindle_action_layout").target
local directory = assert(os.getenv("KINDLE_VOCABULARY_SCENARIO"):match("^(.+)/[^/]+$"))
local action_geometry
if not baseline then
    action_geometry = dofile(directory .. "/action-geometry.lua")
end

local function loadPart(name, ...)
    return assert(loadfile(directory .. "/vocabulary/" .. name .. ".lua"))(...)
end

local fixture = {
    baseline = baseline,
    single_card = os.getenv("KINDLE_VOCABULARY_SINGLE_CARD") == "1",
    dictionary_source_caption = dictionary_source_caption,
    target = target,
    action_geometry = action_geometry,
}
fixture.state = loadPart("state", fixture)
fixture.lookup = loadPart("lookup")
fixture.controls = loadPart("controls", fixture)
fixture.toolbar = loadPart("toolbar", fixture)

local checkAiActions = loadPart("ai-actions", fixture)
local checkAiDictionary = loadPart("ai-dictionary", fixture, checkAiActions)

local checkLongCard = loadPart("long-card", fixture)
local checkDictionaryEditing = loadPart("pencil", fixture)
fixture.filterRecovery = loadPart("filter-recovery", fixture)
local checkVocabularyBackdrop = loadPart("backdrop")
fixture.passage = loadPart("passage", fixture)
local checkReviewLookupOwner = loadPart("review-lookup", fixture)
fixture.secondBook = loadPart("second-book", fixture, checkDictionaryEditing)
local checkVocabularyBootstrap = loadPart("bootstrap")

local checkReviewSource = loadPart("review-source", fixture)
local checkBookFilter = loadPart("book-filter", fixture)
local checkCardFormat = loadPart("card-format", fixture)
local checkPagination = loadPart("pagination", fixture)
local checkVocabularyMenu = loadPart("words-menu",
    fixture, checkReviewSource, checkBookFilter,
    checkCardFormat, checkPagination)

local checkLocalizedToolbar = loadPart("localized-toolbar", fixture)
local checkDictionaryXrayRelease = loadPart("xray-release", fixture)
local checkConfiguredActions = loadPart("configured-actions", fixture, checkDictionaryEditing, checkLocalizedToolbar)

local checkSearch = loadPart("search", fixture, checkVocabularyBackdrop)
local checkReviewScroll = loadPart("review-scroll", fixture, checkLongCard)
local checkReviewGrade = loadPart("review-grade", fixture)
local checkNestedLookup = loadPart("nested-lookup", fixture, checkReviewLookupOwner)
local checkDefinition = loadPart("definition",
    fixture, checkLongCard, checkSearch,
    checkReviewScroll, checkReviewGrade, checkNestedLookup)
local checkManual = loadPart("manual",
    fixture, checkDictionaryXrayRelease, checkVocabularyMenu,
    checkAiDictionary, checkConfiguredActions, checkPagination)

local turnOffVocabularyContext = fixture.controls.turnOffVocabularyContext
local waitForLookup = fixture.lookup.waitForLookup
local vocabularyRow = fixture.state.vocabularyRow
local checkDictionaryToolbar = fixture.toolbar.checkDictionaryToolbar
local widgetAction = fixture.controls.widgetAction
local dismissNotification = fixture.lookup.dismissNotification

return function(reader, point, output, finish)
    local mode = assert(os.getenv("KINDLE_VOCABULARY_MODE"))
    if mode == "pencil" then
        reader.dictionary:onLookupWord("Choice", true)
        waitForLookup(reader, nil, function(popup)
            assert(#popup.results == 2, "Expected two definitions from the fixture dictionaries")
            checkDictionaryEditing(popup, output, true)
            popup:onClose()

            BD.invert()
            reader.dictionary:onLookupWord("Choice", true)
            waitForLookup(reader, nil, function(mirrored)
                checkDictionaryEditing(mirrored, output, true)
                mirrored:onClose()
                BD.resetInvert()
                finish(true)
            end, finish)
        end, finish)
        return
    end
    local exact_boundary = mode == "words-boundary"
    if exact_boundary then mode = "manual-legacy" end
    if mode == "bootstrap" then
        local ok, err = xpcall(function()
            reader:handleEvent(Event:new("ShowVocabBuilder"))
            local widget = assert(reader.vocabbuilder.widget)
            local probe = checkVocabularyBootstrap(widget, output)
            probe:onClose()
            assert(UIManager:getTopmostVisibleWidget() == reader, "Closing Vocabulary lost its reader")
        end, debug.traceback)
        finish(ok, err)
        return
    end
    local function verify(popup)
        assert(popup.lookupword == "Reader" and popup.results[1].dict == "Test dictionary",
            "Unexpected dictionary result for " .. popup.lookupword .. ": " .. tostring(popup.results[1].dict))
        assert(not reader.highlight.highlight_dialog and reader.highlight.selected_text,
            "Dictionary must close the source menu and keep the book selection")
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/dictionary.png")
        assert(not vocabularyRow("Reader"), "Dictionary lookup added a word without a manual action")
        local original_selection = reader.highlight.selected_text
        local button, ai = checkDictionaryToolbar(popup, output, "single")
        local vocab_width, ai_x = button.dimen.w, ai.dimen.x
        if mode == "manual-legacy" then
            reader:handleEvent(Event:new("ShowVocabBuilder"))
            local empty = UIManager:getTopmostVisibleWidget()
            local return_action = widgetAction(empty, "Return")
            assert(empty.title_bar.title_widget.text == "No saved words yet")
            Device.screen:shot(output .. "/vocabulary-empty.png")
            return_action.callback()
            local history = require("luadata"):open(DataStorage:getSettingsDir() .. "/lookup_history.lua", "LookupHistory")
            assert(history:readSetting("lookup_history")[1].word == "Historical", "Dictionary history was lost")
            assert(not vocabularyRow("Historical"), "Dictionary history was imported automatically")
            local db = SQ3.open(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3")
            db:exec("BEGIN IMMEDIATE")
            local ok, err = pcall(button.callback)
            db:exec("ROLLBACK")
            db:close()
            assert(ok, err)
            dismissNotification("Unable to add to Vocabulary.")
            assert(not vocabularyRow("Reader") and button.text == "Add to Vocabulary",
                "A failed manual add left a row or changed the retry button")
        end
        local session = {
            reader = reader, output = output, finish = finish, popup = popup,
            button = button, ai = ai, vocab_width = vocab_width, ai_x = ai_x,
        }
        if mode == "definition" then
            checkDefinition(session)
            return
        end
        checkManual(session, original_selection, mode, exact_boundary)
    end

    local ok, err = xpcall(function()
        reader.doc_props.title = "Test book"
        reader.doc_props.authors = "Test author"
        if mode == "definition" then turnOffVocabularyContext(reader, output) end
        local highlight = reader.highlight
        highlight:onHold(nil, { pos = point })
        highlight:onHoldRelease()
        local dialog = assert(highlight.highlight_dialog)
        for _, row in ipairs(dialog.buttons) do
            for _, button in ipairs(row) do
                if button.icon == "hl.dict" then button.callback() return end
            end
        end
        error("Highlight menu has no Dictionary action")
    end, debug.traceback)
    if not ok then finish(false, err); return end
    waitForLookup(reader, nil, verify, finish)
end
