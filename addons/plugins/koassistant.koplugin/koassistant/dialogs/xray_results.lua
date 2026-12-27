local InfoMessage = require("ui/widget/infomessage")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local openXrayBrowserFromCache = require("koassistant.dialogs.xray_browser")

-- Calculate current reading progress as a decimal (0.0-1.0) directly from the document
-- Lightweight alternative to ContextExtractor:getReadingProgress() for quick checks
local function getProgressDecimal(ui)
    if not ui or not ui.document then return nil end
    local total_pages = ui.document.info and ui.document.info.number_of_pages or 0
    if total_pages == 0 then return nil end
    local current_page
    if ui.document.info.has_pages then
        current_page = ui.view and ui.view.state and ui.view.state.page or 1
    else
        local xp = ui.document:getXPointer()
        current_page = xp and ui.document:getPageFromXPointer(xp) or 1
    end
    -- Flow-aware progress when hidden flows active
    if ui.document.hasHiddenFlows and ui.document:hasHiddenFlows() then
        local visible_at_or_before = 0
        local total_visible = 0
        for page = 1, total_pages do
            if ui.document:getPageFlow(page) == 0 then
                total_visible = total_visible + 1
                if page <= current_page then
                    visible_at_or_before = visible_at_or_before + 1
                end
            end
        end
        if total_visible > 0 then
            return visible_at_or_before / total_visible
        end
    end
    return current_page / total_pages
end

return function(best, ui, query, book_metadata, config, plugin, cleanup_widgets)
    local cached = best.entry

    -- Parse the cached JSON
    local XrayParser = require("koassistant_xray_parser")
    local data = XrayParser.parse(cached.result)

    if not data then
        UIManager:show(InfoMessage:new{
            text = _("Could not parse X-Ray data. Try regenerating the X-Ray cache."),
            timeout = 3,
        })
        return
    end

    -- Search name + alias only (description matches are noise for dictionary lookup)
    local results = XrayParser.searchAll(data, query, { skip_description = true })

    -- Calculate progress gap (only for main X-Ray; sections cover fixed ranges)
    local current_progress = getProgressDecimal(ui)
    local cache_progress = cached.progress_decimal
    local progress_gap = nil
    if not best.is_section and current_progress and cache_progress then
        progress_gap = current_progress - cache_progress
    end

    if #results == 0 then
        -- No results
        local msg = T(_("No results for \"%1\" in X-Ray."), query)
        if best.is_section and best.label then
            msg = T(_("No results for \"%1\" in Section X-Ray: %2."), query, best.label)
        end
        if progress_gap and progress_gap > 0.08 then
            local cache_pct = math.floor(cache_progress * 100 + 0.5)
            local current_pct = math.floor(current_progress * 100 + 0.5)
            msg = msg .. "\n\n" .. T(_("X-Ray covers to %1% (you're at %2%). Updating may find this entry."), cache_pct, current_pct)
        end
        UIManager:show(InfoMessage:new{
            text = msg,
            timeout = 5,
        })
    else
        -- Open X-Ray browser directly
        local XrayBrowser = openXrayBrowserFromCache(ui, data, cached, config, plugin, book_metadata, best,
            next(cleanup_widgets) and cleanup_widgets or nil)

        if #results == 1 then
            -- Single result: navigate directly to item detail
            local result = results[1]
            local name = XrayParser.getItemName(result.item, result.category_key)
            XrayBrowser:showItemDetail(result.item, result.category_key, name)
        else
            -- Multiple results: show search results in browser
            -- Skip "Search other X-Rays" button — cross-section search already ran
            XrayBrowser:showSearchResults(query, true)
        end

        -- Show progress staleness popup (main X-Ray only; sections cover fixed ranges)
        if not best.is_section then
            local book_file = ui.document and ui.document.file
            local dismissed = book_file and plugin._xray_stale_dismissed
                and plugin._xray_stale_dismissed[book_file] == cache_progress
            if not dismissed and progress_gap and progress_gap > 0.08 and plugin then
                local ButtonDialog = require("ui/widget/buttondialog")
                local cache_pct = math.floor(cache_progress * 100 + 0.5)
                local ContextExtractor = require("koassistant_context_extractor")
                local extractor = ContextExtractor:new(ui)
                local current = extractor:getReadingProgress()
                local info_text = T(_("X-Ray covers to %1%"), cache_pct)
                info_text = info_text .. "\n" .. T(_("You're now at %1%."), current.percent)

                local stale_dialog
                stale_dialog = ButtonDialog:new{
                    title = info_text,
                    buttons = {
                        {{
                            text = T(_("Update X-Ray (to %1)"), current.formatted),
                            callback = function()
                                UIManager:close(stale_dialog)
                                if XrayBrowser.menu then
                                    UIManager:close(XrayBrowser.menu)
                                end
                                local action = plugin.action_service:getAction("book", "xray")
                                if action then
                                    if plugin:_checkRequirements(action) then return end
                                    plugin:_executeBookLevelActionDirect(action, "xray")
                                end
                            end,
                        }},
                        {{
                            text = _("Don't remind me this session"),
                            callback = function()
                                UIManager:close(stale_dialog)
                                if not plugin._xray_stale_dismissed then
                                    plugin._xray_stale_dismissed = {}
                                end
                                plugin._xray_stale_dismissed[book_file] = cache_progress
                            end,
                        }},
                    },
                }
                UIManager:show(stale_dialog)
            end
        end
    end
end
