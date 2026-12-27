local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template

local Scan = require("koassistant.reading.browser.scan")
local Windows = require("koassistant.reading.browser.chapter_windows")
local Counts = require("koassistant.reading.chapters.distribution")
local scheduleForMenu = require("koassistant.reading.browser.schedule")
local searchChapter = require("koassistant.reading.browser.chapter_search")

local Distribution = {}

local function reveal(self_ref, data, captured_i, item, category_key, item_title)
    local function do_reveal()
        UIManager:show(Notification:new{
            text = _("Scanning…"),
        })
        scheduleForMenu(self_ref, 0.1, function()
            Scan.count(self_ref, item, data, captured_i)
            data.has_unread = Counts.pending(data)
            -- Rebuild menu in-place, preserving scroll to revealed item
            data._focus_idx = captured_i
            self_ref:_buildDistributionView(item, category_key, item_title, data, true)
        end)
    end
    if not data.spoiler_warned then
        local warn_text = self_ref.scope
            and _("This chapter is outside this Section X-Ray's scope.\n\nReveal mentions?")
            or _("This chapter is beyond your X-Ray coverage and may contain spoilers.\n\nReveal mentions?")
        Windows.confirm(self_ref, warn_text, function()
            data.spoiler_warned = true
            do_reveal()
        end)
    else
        do_reveal()
    end
end

--- Build distribution menu items and display them
--- Called by showItemDistribution for both initial render and in-place refresh
--- @param item table The X-Ray item
--- @param category_key string Category key
--- @param item_title string Display name for the item
--- @param data table Mutable distribution state {chapters, chapter_counts, max_count, ...}
--- @param is_refresh boolean If true, update menu in-place; if false, navigateForward
function Distribution:_buildDistributionView(item, category_key, item_title, data, is_refresh, detail_context)
    local self_ref, menu = self, self.menu
    local chapters = data.chapters
    local chapter_counts = data.chapter_counts
    local count_width = data.max_count > 0 and #tostring(data.max_count) or 1

    local items = {}

    -- "Scan entire document / beyond scope" at top when there are unread/out-of-scope chapters
    if data.has_unread then
        local scan_text = self.scope and _("Scan beyond scope") or _("Scan entire document")
        local scan_hint = self.scope and _("outside section scope") or _("may contain spoilers")
        local function scanAll()
            UIManager:show(Notification:new{ text = _("Scanning document…") })
            scheduleForMenu(self_ref, 0.2, function()
                for j = 1, #chapters do
                    if chapter_counts[j] == nil then
                        Scan.count(self_ref, item, data, j)
                    end
                end
                data.has_unread = false
                data.spoiler_warned = true
                data._focus_idx = nil  -- reset to top after scanning all
                self_ref:_buildDistributionView(item, category_key, item_title, data, true)
            end)
        end
        table.insert(items, {
            text = scan_text,
            mandatory = scan_hint,
            mandatory_dim = true,
            bold = true,
            separator = true,
            callback = function()
                if self_ref.menu ~= menu then return end
                if self_ref.scope and not data.spoiler_warned then
                    Windows.confirm(self_ref,
                        _("This will scan beyond this Section X-Ray's scope.\n\nReveal all mentions?"), scanAll)
                else
                    scanAll()
                end
            end,
        })
    end

    -- Track parent headers and chapter-to-item index mapping (for focus after reveal)
    local whole_chapters = data.has_toc
    local last_parent = false  -- false distinguishes from nil (no parent)
    local chapter_to_item = {}

    for i, chapter in ipairs(chapters) do
        -- Insert parent section header when group changes
        if chapter.parent_title and chapter.parent_title ~= last_parent then
            table.insert(items, {
                text = chapter.parent_title,
                bold = true,
                dim = true,
            })
        end
        last_parent = chapter.parent_title

        local count = chapter_counts[i]
        local display_title = chapter.title or ""
        if chapter.partial then
            whole_chapters = false
            local pages = T(_("Pages %1–%2"), chapter.start_page, chapter.end_page)
            display_title = display_title ~= "" and (display_title .. " (" .. pages .. ")") or pages
        end
        local captured_chapter = chapter

        if not count then
            -- Unread chapter: dimmed, tap to reveal individually
            local captured_i = i
            chapter_to_item[i] = #items + 1
            table.insert(items, {
                text = display_title,
                mandatory = "···",
                mandatory_dim = true,
                dim = true,
                callback = function()
                    if self_ref.menu ~= menu then return end
                    reveal(self_ref, data, captured_i, item, category_key, item_title)
                end,
            })
        else
            -- Mark current chapter with ▶
            if chapter.is_current then
                display_title = "\u{25B6} " .. display_title
            end
            chapter_to_item[i] = #items + 1
            table.insert(items, {
                text = display_title,
                mandatory = Counts.bar(count, data.max_count, nil, count_width),
                mandatory_dim = (count == 0),
                callback = function()
                    if self_ref.menu ~= menu then return end
                    if count > 0 then
                        searchChapter(self_ref, captured_chapter, item, category_key, item_title)
                    else
                        UIManager:show(Notification:new{
                            text = T(_("No X-Ray items in \"%1\"."),
                                captured_chapter.title or _("this chapter")),
                        })
                    end
                end,
            })
        end
    end

    -- Convert focus_idx from chapter index to items index (accounts for headers)
    if data._focus_idx and chapter_to_item[data._focus_idx] then
        data._focus_idx = chapter_to_item[data._focus_idx]
    end

    local title = T(whole_chapters and _("%1 — %2 chapters") or _("%1 — %2 page ranges"),
        item_title, data.has_unread and data.scanned_count or #chapters)

    if is_refresh then
        -- Update menu in-place, preserving scroll position
        self.current_title = title
        self.menu:switchItemTable(title, items, data._focus_idx)
    else
        -- For section X-Rays, scroll to current chapter (or first in-scope)
        local initial_focus
        if self.scope and not data._focus_idx then
            initial_focus = Counts.initialFocus(chapters, chapter_to_item)
        end
        self:navigateForward(title, items, initial_focus or data._focus_idx)
        -- Stash item detail info so back from distribution reopens the TextViewer
        local top = self.nav_stack[#self.nav_stack]
        if top then
            top.reopen_detail = {
                item = item,
                category_key = category_key,
                title = item_title,
                source = detail_context and detail_context.source,
                nav_context = detail_context and detail_context.nav_context,
            }
        end
        -- Close the item detail TextViewer now that distribution is ready underneath
        if detail_context and detail_context.dismiss_viewer then
            detail_context.dismiss_viewer:onClose()
        end
    end
end

return Distribution
