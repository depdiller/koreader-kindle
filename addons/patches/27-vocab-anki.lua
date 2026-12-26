local logger = require("logger")
local userpatch = require("userpatch")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local BD = require("ui/bidi")
local Geom = require("ui/geometry")
local Utf8Proc = require("ffi/utf8proc")
local GestureRange = require("ui/gesturerange")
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
local getDueCardIds = vocabulary.getDueCardIds

local function formatTimeUntil(future_time)
    local unit, n = Presentation.interval(future_time - os.time())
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
    Viewer = Viewer, Presentation = Presentation, formatTimeUntil = formatTimeUntil,
    citation = citation, passagePage = passagePage, passageUnavailable = passageUnavailable,
    viewInBook = viewInBook, deleteCards = deleteCards,
}
local reviewPorts = {
    Viewer = Viewer, formatTimeUntil = formatTimeUntil, rule_height = Strip.rule_height,
    citation = citation, passagePage = passagePage, passageUnavailable = passageUnavailable,
    viewInBook = viewInBook, getReviewCard = vocabulary.getReviewCard, summary = vocabulary.summary,
    saveReview = function(db, card, remembered)
        return writeVocabulary(_("Unable to save review progress."), writes.saveReview, db, card, remembered)
    end,
}
local wordsPorts = {
    Words = Words, WordsRow = WordsRow, strip = Strip, getWords = vocabulary.getWords,
    summary = vocabulary.summary, openCardById = cards.openById, deleteCards = deleteCards,
}

userpatch.registerPatchPluginFunc("vocabbuilder", function(plugin)
    if plugin.prepareVocabularyWidget then return end

    local function bindControls(vbw, DB)
        -- Review state
        vbw._review = Review.new()

        -- List view state
        vbw._view_mode = "list"
        vbw._list_page = 1
        vbw._list_items = nil
        vbw._list_selected = {}
        vbw._list_items_per_page = nil
        vbw._list_pages = 1

        -- Override _populateItems (dispatcher)
        function vbw:_populateItems()
            self.main_content:clear()
            if self._main_group then self._main_group:resetLayout() end
            self.layout = {}

            if self._view_mode == "list" then
                self.title_bar:setLeftIcon("appbar.menu")
                local ok, err = pcall(self._populateListView, self)
                if not ok then
                    logger.warn("Vocab Words: unable to render", err)
                    self:_showState(_("Couldn’t load your cards"), nil, {
                        { _("Retry"), function() self:reloadItems() end },
                    })
                end
            elseif self._review.status == "error" then
                self:_showReviewStatus(_("Couldn’t load your cards"), nil, { _("Retry"), function() self:_startReview() end })
            elseif self._review.status == "done" or self._review.status == "empty" then
                self:_showReviewComplete()
            else
                self:_renderCurrentCard()
            end
        end

        function vbw:_startReview()
            local err = self._review:start(os.time(), getDueCardIds)
            self._view_mode = "card"
            if err then logger.warn("Vocab Review: unable to load queue", err) end
            self:_populateItems()
        end

        function vbw:_backToWords()
            self._view_mode = "list"
            self._list_items = nil
            self._review:clear()
            self.review_quote_widget = nil
            self.review_answer_widget = nil
            self:_populateItems()
        end

        function vbw:reloadItems()
            self._list_items = nil
            if self._view_mode ~= "list" then
                self:_startReview()
            else
                self:_populateItems()
            end
        end

        installReview(vbw, DB, reviewPorts)
        installWords(vbw, wordsPorts)
        installMenu(vbw, resetProgress)

        function vbw:vocabularyCardChanged(id)
            if self._view_mode == "list" then
                self:reloadItems()
            elseif self._review.item and self._review.item.id == id then
                self._review:invalidate()
                self:_renderCurrentCard()
            end
        end

        -- Pagination overrides (mode-aware)
        local orig_nextPage = vbw.nextPage
        function vbw:nextPage()
            if self._view_mode == "list" then
                if self._list_pages > 1 then
                    self._list_page = Words.step(self._list_page, self._list_pages, 1)
                    self:_populateItems()
                end
            elseif orig_nextPage then
                orig_nextPage(self)
            end
        end

        local orig_prevPage = vbw.prevPage
        function vbw:prevPage()
            if self._view_mode == "list" then
                if self._list_pages > 1 then
                    self._list_page = Words.step(self._list_page, self._list_pages, -1)
                    self:_populateItems()
                end
            elseif orig_prevPage then
                orig_prevPage(self)
            end
        end

        local orig_goToPage = vbw.goToPage
        function vbw:goToPage(page)
            if self._view_mode == "list" then
                self._list_page = math.max(1, math.min(page, self._list_pages))
                self:_populateItems()
            elseif orig_goToPage then
                orig_goToPage(self, page)
            end
        end

        -- Re-register Swipe gesture with current dimen
        -- Detach nested state as well. A failed initial render restores the original map.
        local events = {}
        for key, value in pairs(vbw.ges_events) do events[key] = value end
        vbw.ges_events = events
        events.Swipe = {
            GestureRange:new{
                ges = "swipe",
                range = function() return vbw.dimen end,
            }
        }

        local orig_onSwipe = vbw.onSwipe
        local function navigate(self, direction, arg, gesture)
            local action = Words.navigation(self._view_mode, direction)
            if action == "system" then return orig_onSwipe(self, arg, gesture)
            elseif action == "next" then self:nextPage()
            elseif action == "previous" then self:prevPage()
            elseif action == "close" then self:onClose()
            elseif action == "words" then self:_backToWords() end
            return true
        end

        function vbw:onSwipe(arg, gesture)
            return navigate(self, BD.flipDirectionIfMirroredUILayout(gesture.direction), arg, gesture)
        end

        function vbw:onBack()
            return navigate(self, "back")
        end

        -- Close the window and refresh the exposed screen.
        local orig_onClose = vbw.onClose
        local orig_onCloseWidget = vbw.onCloseWidget
        function vbw:onCloseWidget()
            if orig_onCloseWidget then orig_onCloseWidget(self) end
            self._review:clear()
        end
        function vbw:onClose()
            if orig_onClose then
                local ok, err = pcall(orig_onClose, self)
                if not ok then
                    logger.warn("Vocab anki: orig onClose error:", err)
                    pcall(UIManager.close, UIManager, self)
                end
            end
            UIManager:setDirty("all", function()
                return "ui", Geom:new{ w = Screen:getWidth(), h = Screen:getHeight(), x = 0, y = 0 }
            end)
        end
    end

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
