local Screen = require("device").screen
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local openXrayBrowserFromCache = require("koassistant.dialogs.xray_browser")

-- Show cross-section X-Ray search results as a standalone picker Menu.
-- @param grouped_results table From ActionCache.searchAllXrays()
-- @param query string The search query
-- @param ui table UI context
-- @param config table Configuration
-- @param plugin table Plugin reference
-- @param book_metadata table Book metadata
local function showCrossSectionResults(grouped_results, query, ui, config, plugin, book_metadata, cleanup_widgets)
    local Menu = require("ui/widget/menu")
    local XrayParser = require("koassistant_xray_parser")

    -- Count total results across all X-Rays
    local total_results = 0
    for _idx, group in ipairs(grouped_results) do
        total_results = total_results + #group.results
    end

    local items = {}
    for _idx, group in ipairs(grouped_results) do
        -- Section header (non-tappable separator)
        local header_label
        if not group.is_section then
            header_label = _("Main X-Ray")
        else
            header_label = group.label or ""
            if group.scope_summary and group.scope_summary ~= "" then
                header_label = header_label .. " (" .. group.scope_summary .. ")"
            end
        end
        if group.in_range then
            header_label = "▸ " .. header_label
        end
        table.insert(items, {
            text = header_label,
            bold = true,
            dim = false,
            separator = true,
            callback = function() end, -- non-tappable but needs callback for Menu
        })

        -- Result items under this section
        for _idx2, result in ipairs(group.results) do
            local item_name = XrayParser.getItemName(result.item, result.category_key)
            local match_label = result.category_label
            if result.match_field == "alias" then
                match_label = match_label .. " (" .. _("alias") .. ")"
            elseif result.match_field == "description" then
                match_label = match_label .. " (" .. _("desc.") .. ")"
            end

            local captured_group = group
            local captured_result = result
            local captured_name = item_name
            table.insert(items, {
                text = "  " .. item_name,
                mandatory = match_label,
                mandatory_dim = true,
                callback = function()
                    -- Open that section's X-Ray browser at this item
                    local best = {
                        entry = captured_group.cache_entry,
                        key = captured_group.key,
                        is_section = captured_group.is_section,
                        label = captured_group.label,
                    }
                    local data = XrayParser.parse(captured_group.cache_entry.result)
                    if not data then return end
                    local XrayBrowser = openXrayBrowserFromCache(
                        ui, data, captured_group.cache_entry, config, plugin, book_metadata, best,
                        cleanup_widgets)
                    XrayBrowser:showItemDetail(
                        captured_result.item, captured_result.category_key, captured_name)
                end,
            })
        end
    end

    local title = T(_("Results for \"%1\" (%2 across %3)"),
        query, total_results, #grouped_results)

    local results_menu = Menu:new{
        title = title,
        item_table = items,
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        single_line = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
        -- No close_callback (Menu calls it after EVERY item tap, not just X button)
        -- No onReturn (hides the return arrow; X button works via Menu's default onClose)
    }

    -- Add results menu to cleanup list so browser can close it during book text search
    if cleanup_widgets then
        table.insert(cleanup_widgets, results_menu)
    end

    UIManager:show(results_menu)
end

return showCrossSectionResults
