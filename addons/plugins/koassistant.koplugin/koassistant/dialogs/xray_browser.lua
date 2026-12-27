local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

-- Open X-Ray browser with cached data and metadata
-- Returns the XrayBrowser module for chaining (e.g., showItemDetail, showSearchResults)
local function openXrayBrowserFromCache(ui, data, cached, config, plugin, book_metadata, best, cleanup_widgets)
    local XrayBrowser = require("koassistant_xray_browser")
    local ActionCache = require("koassistant_action_cache")
    local Notification = require("ui/widget/notification")
    local config_features = (config or {}).features or {}

    local book_title = (book_metadata and book_metadata.title) or ""
    local source_label = ActionCache.describeBookSource(cached)
    local formatted_date = cached.timestamp
        and os.date("%Y-%m-%d", cached.timestamp)

    local browser_metadata = {
        title = book_title,
        progress = cached.progress_decimal and
            (math.floor(cached.progress_decimal * 100 + 0.5) .. "%"),
        model = cached.model,
        timestamp = cached.timestamp,
        book_file = ui and ui.document and ui.document.file,
        enable_emoji = config_features.enable_emoji_icons == true,
        configuration = config,
        plugin = plugin,
        source_label = source_label,
        sent_book_sources = cached.sent_book_sources,
        formatted_date = formatted_date,
        progress_decimal = cached.progress_decimal,
        full_document = cached.full_document,
        previous_progress = cached.previous_progress_decimal and
            (math.floor(cached.previous_progress_decimal * 100 + 0.5) .. "%"),
        cache_metadata = {
            cache_type = "xray",
            book_title = book_title,
            progress_decimal = cached.progress_decimal,
            model = cached.model,
            timestamp = cached.timestamp,
            used_annotations = cached.used_annotations,
            used_book_text = cached.used_book_text,
        },
    }

    -- Section X-Ray: set scope metadata and override progress display
    if best and best.is_section then
        local scope_start = cached.scope_start_page
        local scope_end = cached.scope_end_page
        local scope_summary = cached.scope_page_summary
        -- Reconvert XPointers to current pages if book is open
        local doc = ui and ui.document
        if doc and doc.getPageFromXPointer and cached.scope_start_xpointer then
            local new_start = doc:getPageFromXPointer(cached.scope_start_xpointer)
            if new_start then scope_start = new_start end
            if cached.scope_end_xpointer then
                local new_end = doc:getPageFromXPointer(cached.scope_end_xpointer)
                if new_end then scope_end = new_end - 1 end
            else
                local total = doc.info.number_of_pages or 0
                if doc.hasHiddenFlows and doc:hasHiddenFlows() then
                    for page = total, 1, -1 do
                        if doc:getPageFlow(page) == 0 then scope_end = page; break end
                    end
                else
                    scope_end = total
                end
            end
            local vis_start = doc.getPageNumberInFlow and doc:getPageNumberInFlow(scope_start) or scope_start
            local vis_end = doc.getPageNumberInFlow and doc:getPageNumberInFlow(scope_end) or scope_end
            scope_summary = T(_("pp %1–%2"), vis_start, vis_end)
        end
        browser_metadata.scope = {
            label = best.label or cached.scope_label,
            start_page = scope_start,
            end_page = scope_end,
            page_summary = scope_summary,
            cache_key = best.key,
        }
        browser_metadata.progress = _("Complete")
        browser_metadata.full_document = true
    end

    -- Pass cleanup widgets so browser can close them when launching book text search
    browser_metadata._cleanup_widgets = cleanup_widgets

    XrayBrowser:show(data, browser_metadata, ui, function()
        ActionCache.clearXrayCache(ui.document.file)
        UIManager:show(Notification:new{
            text = T(_("%1 deleted"), "X-Ray"),
            timeout = 2,
        })
    end)
    return XrayBrowser
end

return openXrayBrowserFromCache
