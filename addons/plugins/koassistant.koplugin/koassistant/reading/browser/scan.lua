local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local XrayParser = require("koassistant_xray_parser")

local Chapters = require("koassistant.reading.browser.chapters")
local scheduleForMenu = require("koassistant.reading.browser.schedule")
local Counts = require("koassistant.reading.chapters.distribution")

local Scan = {}

function Scan.count(browser, item, data, index)
    local _raw, lower = browser:_getChapterText(data.chapters[index])
    local count = lower ~= "" and XrayParser.countItemOccurrences(item, lower) or 0
    Counts.record(data, index, count)
end

--- Show distribution of a single item's mentions across all chapters
--- Entry point: "Appearances" button in item detail view
--- @param item table The X-Ray item
--- @param category_key string Category key
--- @param item_title string Display name for the item
function Scan:showItemDistribution(item, category_key, item_title, detail_context)
    if not self.ui or not self.ui.document then
        UIManager:show(InfoMessage:new{
            text = _("No book open."),
            timeout = 3,
        })
        return
    end

    -- Check per-session cache (keyed by item table reference)
    self._dist_cache = self._dist_cache or {}
    local cache_key = tostring(item)
    local cached = self._dist_cache[cache_key]
    if cached then
        self:_buildDistributionView(item, category_key, item_title, cached, false, detail_context)
        return
    end

    UIManager:show(Notification:new{
        text = _("Computing distribution…"),
    })

    local self_ref = self
    scheduleForMenu(self_ref, 0.2, function()
        local viewer = detail_context and detail_context.dismiss_viewer
        if viewer and self_ref._detail_viewer ~= viewer then return end
        -- Get all chapters (pass coverage_page for spoiler gating)
        local chapters, toc_info = Chapters.all(self_ref.ui, nil, self_ref.coverage_page, self_ref.scope)
        if not chapters then
            chapters, toc_info = Chapters.ranges(self_ref.ui, self_ref.coverage_page, self_ref.scope)
        end
        if not chapters or #chapters == 0 then
            UIManager:show(InfoMessage:new{
                text = _("Could not determine chapter structure."),
                timeout = 3,
            })
            return
        end

        local data = Counts.new(chapters, toc_info and toc_info.has_toc)
        for i, chapter in ipairs(chapters) do
            if chapter.unread or chapter.out_of_scope then
                data.has_unread = true
            else
                Scan.count(self_ref, item, data, i)
            end
        end

        if data.total_mentions == 0 and data.scanned_count > 0 and not data.has_unread then
            local msg = self_ref.ui.document.info.has_pages
                and T(_("No mentions of \"%1\" found. PDF text extraction may not be available for this document."), item_title)
                or T(_("No mentions of \"%1\" found in book text."), item_title)
            UIManager:show(InfoMessage:new{
                text = msg,
                timeout = 5,
            })
            return
        end

        self_ref._dist_cache[cache_key] = data
        self_ref:_buildDistributionView(item, category_key, item_title, data, false, detail_context)
    end)
end

return Scan
