local _ = require("koassistant_gettext")
local T = require("ffi/util").template

local Coverage = require("koassistant.reading.chapters.coverage")
local Boundaries = require("koassistant.reading.chapters.boundaries")
local hierarchy = require("koassistant.reading.chapters.hierarchy")

local Chapters = {}

function Chapters.page(ui)
    if ui.document.info.has_pages then
        -- PDF/DJVU
        return ui.view and ui.view.state and ui.view.state.page or 1
    else
        -- EPUB/reflowable
        local xp = ui.document:getXPointer()
        return xp and ui.document:getPageFromXPointer(xp) or 1
    end
end

local function visibleContents(ui)
    local toc = ui.toc and ui.toc.toc
    if not toc or #toc == 0 then
        return nil
    end

    -- Filter out TOC entries from hidden flows
    local effective_toc = toc
    if ui.document.hasHiddenFlows and ui.document:hasHiddenFlows() then
        effective_toc = {}
        for _idx, entry in ipairs(toc) do
            if entry.page and ui.document:getPageFlow(entry.page) == 0 then
                table.insert(effective_toc, entry)
            end
        end
        if #effective_toc == 0 then
            return nil
        end
    end
    return effective_toc
end

function Chapters.current(ui, target_depth)
    local contents = visibleContents(ui)
    if not contents then return nil, { has_toc = false, max_depth = 0, entry_count = 0 } end
    local pages = ui.document.info.number_of_pages or 0
    return Boundaries.current(contents, Chapters.page(ui), pages, target_depth)
end

function Chapters.all(ui, target_depth, coverage_page, scope)
    local contents = visibleContents(ui)
    if not contents then return nil, { has_toc = false, max_depth = 0, entry_count = 0 } end
    local pages = ui.document.info.number_of_pages or 0
    return Boundaries.all(contents, Chapters.page(ui), pages, target_depth, coverage_page, scope)
end

function Chapters.hierarchy(ui, coverage_page, scope)
    local contents = visibleContents(ui)
    if not contents then return nil, 0 end
    local pages = ui.document.info.number_of_pages or 0
    return hierarchy(contents, Chapters.page(ui), pages, coverage_page, scope)
end

--- Get ALL page-range chunks for books without usable TOC
--- Scoped chunks stop at both section boundaries. Unscoped chunks use reading progress.
--- @param ui table KOReader UI instance
--- @return table chapters Array of {title, start_page, end_page, depth, is_current, unread, out_of_scope}
--- @return table toc_info {has_toc = false, max_depth = 0}
function Chapters.ranges(ui, coverage_page, scope)
    local total_pages = ui.document.info.number_of_pages or 0
    local current_page = Chapters.page(ui)
    local chapters = Coverage.ranges(current_page, total_pages, coverage_page, scope)
    for _idx, chapter in ipairs(chapters) do
        chapter.title = T(_("Pages %1–%2"), chapter.start_page, chapter.end_page)
    end
    return chapters, { has_toc = false, max_depth = 0 }
end

--- Get page-range chapter for books without usable TOC
--- @param ui table KOReader UI instance
--- @return table chapter {title, start_page, end_page, depth}
--- @return table toc_info {has_toc = false, max_depth = 0}
function Chapters.range(ui)
    local total_pages = ui.document.info.number_of_pages or 0
    local current_page = Chapters.page(ui)
    local chapter = Coverage.range(current_page, total_pages)
    chapter.title = T(_("Pages %1–%2"), chapter.start_page, chapter.end_page)
    return chapter, { has_toc = false, max_depth = 0 }
end

return Chapters
