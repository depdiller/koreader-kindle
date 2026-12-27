local ButtonDialog = require("ui/widget/buttondialog")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local XrayParser = require("koassistant_xray_parser")

local Overlay = require("koassistant.reading.browser.overlay")
local Terms = require("koassistant.reading.chapters.terms")

local function pickTerm(self_ref, ch_text_lower, search_name, alias_terms, navigateAndSearch)
    local picker
    local buttons = {}
    local function add(term)
        local hits = Terms.count(ch_text_lower, term)
        table.insert(buttons, {{
            text = hits > 0 and term .. " (" .. hits .. ")" or term,
            callback = function()
                if self_ref._search_picker ~= picker or not UIManager:isWidgetShown(picker) then return end
                UIManager:close(picker)
                navigateAndSearch(term, false)
            end,
        }})
    end
    add(search_name)
    for _, alias in ipairs(alias_terms) do add(alias) end
    picker = ButtonDialog:new{
        title = _("Search for:"),
        buttons = buttons,
    }
    local on_close = picker.onCloseWidget
    function picker:onCloseWidget()
        if self_ref._search_picker == self then self_ref._search_picker = nil end
        if on_close then return on_close(self) end
    end
    self_ref._search_picker = picker
    UIManager:show(picker)
end

local function searchChapter(self_ref, captured_chapter, item, category_key, item_title)
    local captured_ui = self_ref.ui
    local document = captured_ui and captured_ui.document
    if not document or not captured_ui.search then return end
    local search_name, alias_terms = Terms.names(item, item_title)
    if #search_name <= 2 then return end

    -- The browser menu closes before the search. ReaderUI can outlive or
    -- replace its document, including a new instance at the very same path.
    local opening, menu = self_ref._opening, self_ref.menu
    local file, search = document.file, captured_ui.search
    local plugin, scope = self_ref.metadata.plugin, self_ref.scope
    local function isCurrent()
        return self_ref._opening == opening and self_ref.ui == captured_ui
            and rawequal(captured_ui.document, document)
            and document.file == file and captured_ui.search == search
            and self_ref.metadata and self_ref.metadata.plugin == plugin and self_ref.scope == scope
    end

    -- Close browser, navigate to chapter, then search
    local function navigateAndSearch(term, use_regex)
        if not isCurrent() or not menu or self_ref.menu ~= menu then return end
        -- Close underlying widgets that would block search highlights
        -- (e.g., dictionary popup, cross-section results menu)
        if self_ref._cleanup_widgets then
            for _, widget in pairs(self_ref._cleanup_widgets) do
                if UIManager:isWidgetShown(widget) then UIManager:close(widget) end
            end
        end
        UIManager:close(menu)
        captured_ui:handleEvent(Event:new("GotoPage", captured_chapter.start_page))
        UIManager:scheduleIn(0.2, function()
            if not isCurrent() then return end
            if use_regex then
                search.last_search_text = term
                search.use_regex = true
                search.case_insensitive = true
                search:onShowSearchDialog(term, 0, true, true)
            else
                search:searchCallback(0, term)
            end
            -- Show floating "Back to X-Ray" button after search starts
            UIManager:scheduleIn(0.3, function()
                if not isCurrent() then return end
                Overlay.show(self_ref, {
                    ui = captured_ui,
                    plugin_ref = plugin,
                    category_key = category_key,
                    item_name = item_title,
                    scope = scope,
                })
            end)
        end)
    end
    -- PDF documents don't support regex search (no getAndClearRegexSearchError)
    local can_regex = not document.info.has_pages
    if not can_regex and #alias_terms > 0 then
        -- PDF with aliases: show picker for which term to search
        -- Count per-term hits (text already cached from distribution scan)
        local _raw, ch_text_lower = self_ref:_getChapterText(captured_chapter)
        pickTerm(self_ref, ch_text_lower, search_name, alias_terms, navigateAndSearch)
    elseif can_regex and (#alias_terms > 0
            or XrayParser.containsArabic(search_name)) then
        -- EPUB: build regex pattern
        -- For Arabic terms: diacritics-tolerant regex so
        -- "الفلق" matches "ٱلْفَلَقِ" in diacritized text
        local pattern = Terms.pattern(search_name, alias_terms, XrayParser.buildArabicSearchRegex)
        navigateAndSearch(pattern, true)
    else
        -- Non-Arabic single term or PDF: plain search
        navigateAndSearch(search_name, false)
    end
end

return searchChapter
