local ButtonDialog = require("ui/widget/buttondialog")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local XrayParser = require("koassistant_xray_parser")

local Overlay = require("koassistant.reading.browser.overlay")
local Terms = require("koassistant.reading.chapters.terms")

local function pickTerm(self_ref, ch_text_lower, search_name, alias_terms, navigateAndSearch)
    local buttons = {}
    local function add(term)
        local hits = Terms.count(ch_text_lower, term)
        table.insert(buttons, {{
            text = hits > 0 and term .. " (" .. hits .. ")" or term,
            callback = function()
                UIManager:close(self_ref._search_picker)
                navigateAndSearch(term, false)
            end,
        }})
    end
    add(search_name)
    for _, alias in ipairs(alias_terms) do add(alias) end
    self_ref._search_picker = ButtonDialog:new{
        title = _("Search for:"),
        buttons = buttons,
    }
    UIManager:show(self_ref._search_picker)
end

local function searchChapter(self_ref, captured_chapter, item, category_key, item_title)
    local captured_ui = self_ref.ui
    local search_name, alias_terms = Terms.names(item, item_title)
    if not captured_ui.search or #search_name <= 2 then return end

    -- Close browser, navigate to chapter, then search
    local function navigateAndSearch(term, use_regex)
        -- Close underlying widgets that would block search highlights
        -- (e.g., dictionary popup, cross-section results menu)
        if self_ref._cleanup_widgets then
            for _, widget in pairs(self_ref._cleanup_widgets) do
                if UIManager:isWidgetShown(widget) then UIManager:close(widget) end
            end
        end
        local plugin = self_ref.metadata.plugin
        local scope = self_ref.scope
        UIManager:close(self_ref.menu)
        captured_ui:handleEvent(Event:new("GotoPage", captured_chapter.start_page))
        UIManager:scheduleIn(0.2, function()
            if not captured_ui.document then return end
            if use_regex then
                captured_ui.search.last_search_text = term
                captured_ui.search.use_regex = true
                captured_ui.search.case_insensitive = true
                captured_ui.search:onShowSearchDialog(term, 0, true, true)
            else
                captured_ui.search:searchCallback(0, term)
            end
            -- Show floating "Back to X-Ray" button after search starts
            UIManager:scheduleIn(0.3, function()
                if not captured_ui.document then return end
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
    local can_regex = not captured_ui.document.info.has_pages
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
