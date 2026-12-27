local logger = require("logger")
local userpatch = require("userpatch")
local UIManager = require("ui/uimanager")
local Utf8Proc = require("ffi/utf8proc")
local Notification = require("ui/widget/notification")
local SQ3 = require("lua-ljsqlite3/init")
local DataStorage = require("datastorage")
local _ = require("gettext")
local T = require("ffi/util").template
local Quote = require("kindle_quote_style")
local Passage = require("kindle_vocab_passage")

logger.info("Applying vocab anki patch")

local db_location = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"
local modules = DataStorage:getDataDir() .. "/patches/kindlehf/vocabulary/"
local SQLite = dofile(modules .. "sqlite.lua")
local Queries = dofile(modules .. "queries.lua")
local Writes = dofile(modules .. "writes.lua")
local Review = dofile(modules .. "review.lua")
local Viewer = dofile(modules .. "viewer.lua")
local WordsRow = dofile(modules .. "words-row.lua")
local Presentation = dofile(modules .. "presentation.lua")
local Words = dofile(modules .. "words.lua")
local Strip = dofile(DataStorage:getDataDir() .. "/patches/kindlehf/ui/action-strip.lua")
local cardDialog = dofile(modules .. "card-dialog.lua")
local installReview = dofile(modules .. "review-panel.lua")
local installWords = dofile(modules .. "words-panel.lua")
local mountWindow = dofile(modules .. "window.lua")
local installMenu = dofile(modules .. "menu.lua")
local installSession = dofile(modules .. "session.lua")
local installWordsCommands = dofile(modules .. "words-commands.lua")
local installList = dofile(modules .. "words-list.lua")
local appendPager = dofile(modules .. "words-pager.lua")
local bindEvents = dofile(modules .. "window-events.lua")

local function openVocabulary(...)
    return SQ3.open(...)
end
local function completeCards(conn)
    return package.loaded.vocab_notes.completeCardCondition(conn)
end

-- Resolve the clock at the same time as the view, including after a clock change.
local function now() return os.time() end

local vocabulary = Queries.new(SQLite, openVocabulary, db_location, Utf8Proc.lowercase, now, completeCards)
local writes = Writes.new(SQLite, openVocabulary, db_location, now, completeCards)

local function formatTimeUntil(future_time)
    local unit, n = Presentation.interval(future_time - now())
    if unit == "seconds" then return T(_("%1s"), n) end
    if unit == "minutes" then return T(_("%1m"), n) end
    if unit == "hours" then return T(_("%1h"), n) end
    if unit == "days" then return T(_("%1d"), n) end
    return _("now")
end

local function writeVocabulary(message, write, ...)
    local result, problem, cleanup_problem = write(...)
    if cleanup_problem then logger.warn("Vocab Anki: database write cleanup failed", cleanup_problem) end
    if problem then
        logger.warn("Vocab Anki: database write failed", problem)
        UIManager:show(Notification:new{ text = message })
    end
    return result
end

local function deleteCards(ids)
    return writeVocabulary(_("Unable to delete vocabulary."), writes.deleteCards, ids)
end

local function resetProgress()
    return writeVocabulary(_("Unable to reset review progress."), writes.resetProgress)
end

local function citation(item)
    return Presentation.citation(item, package.loaded.vocab_notes.decodeSource(item), Quote.mark)
end

local function passagePage(item, reader)
    if reader then
        local position, source_matches, range = package.loaded.vocab_notes.resolveSource(item, reader)
        local page, page_count = Passage.pageFor(reader, position)
        return page, page_count, source_matches, range
    end
end

local function passageUnavailable()
    UIManager:show(Notification:new{ text = _("This passage is no longer available.") })
end

local function viewInBook(item, reader, owner, on_source_lost)
    local page, page_count, source_matches, range = passagePage(item, reader)
    if not page then return false end
    Passage.show(owner, reader, page, page_count, source_matches, { range = range, on_lost = on_source_lost })
    return true
end

local cards = cardDialog{
    now = now, notes = function() return package.loaded.vocab_notes end,
    edit = function(item, text, dialog, saved)
        package.loaded.vocab_selection(item.word, text, nil, nil, {
            owner = dialog, expected = item, on_saved = saved,
        })
    end,
    Viewer = Viewer, Presentation = Presentation, formatTimeUntil = formatTimeUntil,
    citation = citation, passagePage = passagePage, passageUnavailable = passageUnavailable,
    viewInBook = viewInBook, deleteCards = deleteCards,
}
local reviewPorts = {
    Viewer = Viewer, formatTimeUntil = formatTimeUntil, rule_height = Strip.rule_height,
    citation = citation, passagePage = passagePage, passageUnavailable = passageUnavailable,
    viewInBook = viewInBook,
}
local listPorts = {
    Words = Words, WordsRow = WordsRow, strip = Strip, now = now,
    openCardById = cards.openById, appendPager = appendPager,
}
local wordsPorts = {
    Words = Words, getWords = vocabulary.getWords, summary = vocabulary.summary,
    deleteCards = deleteCards, warn = logger.warn,
    close = function(dialog) UIManager:close(dialog) end,
}

local function bindControls(vbw, DB)
    installSession(vbw, {
        Review = Review, now = now, warn = logger.warn, resetProgress = resetProgress,
        getDueCardIds = vocabulary.getDueCardIds, getReviewCard = vocabulary.getReviewCard,
        summary = vocabulary.summary, shown = function(view) return UIManager:isWidgetShown(view) end,
        saveReview = function(card, remembered)
            return writeVocabulary(_("Unable to save review progress."), writes.saveReview, DB, card, remembered)
        end,
    })
    installWordsCommands(vbw, wordsPorts)
    installReview(vbw, reviewPorts, function(item, remembered)
        local trial = { review_count = item.review_count, streak_count = item.streak_count }
        DB:gotOrForgot(trial, remembered)
        return formatTimeUntil(trial.due_time)
    end)
    installWords(vbw)
    installList(vbw, listPorts)
    installMenu(vbw)
    bindEvents(vbw, Words)
end

userpatch.registerPatchPluginFunc("vocabbuilder", function(plugin)
    if plugin.prepareVocabularyWidget then return end

    function plugin:prepareVocabularyWidget(widget, DB)
        if widget._anki_patched then return end
        local original = {}
        for key, value in pairs(widget) do original[key] = value end
        local ok, err = pcall(mountWindow, widget, Strip, function(view) bindControls(view, DB) end)
        if ok then
            widget._anki_patched = true
        else
            for key in pairs(widget) do
                if original[key] == nil then widget[key] = nil end
            end
            for key, value in pairs(original) do widget[key] = value end
            logger.warn("Vocab anki patch error:", err)
        end
    end

    logger.info("Vocab anki patch applied successfully")
end)

package.loaded.vocab_card = cards.open
package.loaded.vocab_compare = cards.open
logger.info("Vocab anki patch loaded")
