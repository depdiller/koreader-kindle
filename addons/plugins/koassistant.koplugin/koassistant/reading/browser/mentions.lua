local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local XrayParser = require("koassistant_xray_parser")

local Chapters = require("koassistant.reading.browser.chapters")
local ChapterText = require("koassistant.reading.browser.chapter_text")
local scheduleForMenu = require("koassistant.reading.browser.schedule")
local appendRows = require("koassistant.reading.browser.mention_rows")

local Mentions = {}

local function readChapter(self_ref, chapter, is_all)
    local text, chapter_title
    if is_all then
        -- Aggregate: page range depends on context
        -- Section X-Ray "all" = scope bounds; main X-Ray "all" = max(coverage, reading)
        -- "all_reveal" = entire book
        local total_pages = self_ref.ui.document.info.number_of_pages or 0
        if total_pages == 0 then
            UIManager:show(InfoMessage:new{
                text = _("Could not determine book length."),
                timeout = 3,
            })
            return
        end
        local start_page = 1
        local end_page
        if self_ref.scope and chapter ~= "all_reveal" then
            -- Section X-Ray: scope bounds
            start_page = self_ref.scope_start or 1
            end_page = self_ref.scope_end or total_pages
        elseif chapter == "all_reveal" then
            end_page = total_pages
        else
            local current_page = Chapters.page(self_ref.ui)
            end_page = current_page
            if self_ref.coverage_page then
                end_page = math.max(self_ref.coverage_page, current_page)
            end
            if end_page > total_pages then end_page = total_pages end
        end
        local all_chapter = { start_page = start_page, end_page = end_page }
        text = self_ref:_getChapterText(all_chapter)
        chapter_title = ""
    elseif type(chapter) == "table" then
        -- Specific chapter from picker
        text = self_ref:_getChapterText(chapter)
        chapter_title = chapter.title or ""
    else
        -- Current chapter (default — deepest TOC match)
        text, chapter_title = ChapterText.current(self_ref.ui, nil, self_ref)
    end

    if not text or text == "" then
        local msg
        if is_all then
            msg = self_ref.ui.document.info.has_pages
                and _("Could not extract book text. PDF text extraction may not be available for this document.")
                or _("Could not extract book text.")
        else
            msg = self_ref.ui.document.info.has_pages
                and _("Could not extract chapter text. PDF text extraction may not be available for this document.")
                or _("Could not extract chapter text.")
        end
        UIManager:show(InfoMessage:new{
            text = msg,
            timeout = 5,
        })
        return
    end
    return text, chapter_title
end

local function showResults(self_ref, chapter, is_all, chapter_title, found)
    -- Build menu items
    local items = {}

    -- Chapter picker button at top
    local menu = self_ref.menu
    local picker_label
    local chapter_depth = type(chapter) == "table" and chapter.depth or nil
    if is_all then
        if self_ref.scope and chapter ~= "all_reveal" then
            picker_label = T(_("Entire section (%1) \u{25BE}"), self_ref.scope.page_summary or "")
        elseif chapter == "all_reveal" or self_ref.is_complete then
            picker_label = _("Entire document \u{25BE}")
        else
            picker_label = T(_("To %1 \u{25BE}"), self_ref.metadata.progress or "?%")
        end
    elseif chapter_title and chapter_title ~= "" then
        picker_label = chapter_title .. " \u{25BE}"
    else
        picker_label = _("This Chapter \u{25BE}")
    end

    table.insert(items, {
        text = picker_label,
        mandatory = chapter_depth and chapter_depth > 1 and ("Lv." .. chapter_depth) or nil,
        mandatory_dim = true,
        bold = true,
        callback = function()
            if self_ref.menu ~= menu then return end
            self_ref:showChapterPicker(chapter)
        end,
        separator = true,
    })

    if #found == 0 then
        -- No results: show picker with empty-state message so user can try other chapters
        table.insert(items, {
            text = _("No X-Ray items found in this text."),
            dim = true,
        })
    end

    appendRows(self_ref, items, found)

    -- Title
    local title
    if is_all then
        if chapter == "all_reveal" or self_ref.is_complete then
            title = T(_("Entire document — %1 mentions"), #found)
        else
            title = T(_("To %1 — %2 mentions"), self_ref.metadata.progress or "?%", #found)
        end
    elseif chapter_title and chapter_title ~= "" then
        title = T(_("%1 — %2 mentions"), chapter_title, #found)
    else
        title = T(_("This Chapter — %1 mentions"), #found)
    end

    self_ref:navigateForward(title, items)
end

function Mentions:showMentions(chapter)
    if not self.ui or not self.ui.document then
        UIManager:show(InfoMessage:new{
            text = _("No book open."),
            timeout = 3,
        })
        return
    end

    -- Section X-Rays: default to entire scope instead of current chapter
    if chapter == nil and self.scope then
        chapter = "all"
    end

    -- Determine notification text
    local is_all = (chapter == "all" or chapter == "all_reveal")
    local notif_text = is_all and _("Analyzing book…") or _("Analyzing chapter…")
    UIManager:show(Notification:new{ text = notif_text })

    local self_ref = self
    scheduleForMenu(self_ref, 0.2, function()
        local text, chapter_title = readChapter(self_ref, chapter, is_all)
        if not text then return end
        local found = XrayParser.findItemsInChapter(self_ref.xray_data, text)
        showResults(self_ref, chapter, is_all, chapter_title, found)
    end)
end

return Mentions
