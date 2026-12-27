local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local XrayParser = require("koassistant_xray_parser")

local Search = {}

function Search:showSearch()
    local self_ref = self

    local input_dialog
    input_dialog = InputDialog:new{
        title = _("Search X-Ray"),
        input = "",
        input_hint = _("Name, term, description..."),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(input_dialog)
                    end,
                },
                {
                    text = _("Search"),
                    is_enter_default = true,
                    callback = function()
                        local query = input_dialog:getInputText()
                        UIManager:close(input_dialog)
                        if query and query ~= "" then
                            self_ref:showSearchResults(query)
                        end
                    end,
                },
            },
        },
    }
    UIManager:show(input_dialog)
    input_dialog:onShowKeyboard()
end

--- Count other X-Rays available for cross-search (excludes current browser's X-Ray).
--- @return number count Number of other X-Rays
function Search:_countOtherXrays()
    local book_file = self.metadata.book_file
    if not book_file then return 0 end
    local ActionCache = require("koassistant_action_cache")
    local sections = ActionCache.getSectionXrays(book_file)
    local main = ActionCache.getXrayCache(book_file)
    local total = #sections + (main and main.result and 1 or 0)
    return total > 1 and (total - 1) or 0
end

--- Open another X-Ray's browser from cross-section search results.
--- @param group table A result group from searchAllXrays()
--- @param result table A search result item to navigate to
function Search:_openOtherXrayAtItem(group, result)
    local data = XrayParser.parse(group.cache_entry.result)
    if not data then return end
    local ActionCache = require("koassistant_action_cache")

    -- Merge user aliases
    if self.metadata.book_file then
        local user_aliases = ActionCache.getUserAliases(self.metadata.book_file)
        if next(user_aliases) then
            XrayParser.mergeUserAliases(data, user_aliases)
        end
    end

    -- Build scope for section X-Rays
    local scope = nil
    if group.is_section then
        scope = {
            label = group.label,
            start_page = group.cache_entry.scope_start_page,
            end_page = group.cache_entry.scope_end_page,
            page_summary = group.scope_summary or group.cache_entry.scope_page_summary,
            cache_key = group.key,
        }
    end

    local ce = group.cache_entry
    local browser_metadata = {
        title = self.metadata.title,
        progress = ce.progress_decimal and (math.floor(ce.progress_decimal * 100 + 0.5) .. "%"),
        model = ce.model,
        timestamp = ce.timestamp,
        book_file = self.metadata.book_file,
        enable_emoji = self.metadata.enable_emoji,
        configuration = self.metadata.configuration,
        plugin = self.metadata.plugin,
        progress_decimal = ce.progress_decimal,
        full_document = ce.full_document,
        scope = scope,
        _cleanup_widgets = self._cleanup_widgets,  -- preserve across X-Ray swaps
    }

    -- XrayBrowser is a singleton — close current browser before opening the new one.
    -- User returns to the book when they close the new browser.
    if self.menu then
        UIManager:close(self.menu)
    end
    self:show(data, browser_metadata, self.ui)
    local item_name = XrayParser.getItemName(result.item, result.category_key)
    self:showItemDetail(result.item, result.category_key, item_name)
end

function Search:showSearchResults(query, skip_cross_search)
    local results = XrayParser.searchAll(self.xray_data, query)

    local items = {}
    local self_ref = self

    -- Show X-Ray identity header when launched from external lookup
    -- (user needs to know which X-Ray these results are from)
    if skip_cross_search then
        local header
        if self.scope then
            header = self.scope.label or ""
            if self.scope.page_summary and self.scope.page_summary ~= "" then
                header = header .. " (" .. self.scope.page_summary .. ")"
            end
        else
            header = _("Main X-Ray")
        end
        table.insert(items, {
            text = header,
            bold = true,
            separator = true,
            callback = function() end,
        })
    end

    if #results == 0 then
        -- Dimmed "no results" message
        table.insert(items, {
            text = _("No results in this X-Ray"),
            dim = true,
            callback = function() end,
        })
    else
        -- Build nav entries for prev/next navigation in detail view
        local nav_entries = {}
        for _idx, result in ipairs(results) do
            table.insert(nav_entries, {
                item = result.item,
                category_key = result.category_key,
                name = XrayParser.getItemName(result.item, result.category_key),
            })
        end

        for _idx, result in ipairs(results) do
            local nav_entry = nav_entries[_idx]
            local match_label = result.category_label
            if result.match_field == "alias" then
                match_label = match_label .. " (" .. _("alias") .. ")"
            elseif result.match_field == "description" then
                match_label = match_label .. " (" .. _("desc.") .. ")"
            end

            local captured_idx = _idx
            table.insert(items, {
                text = nav_entry.name,
                mandatory = match_label,
                mandatory_dim = true,
                callback = function()
                    self_ref:showItemDetail(nav_entry.item, nav_entry.category_key, nav_entry.name, nil, {
                        entries = nav_entries, index = captured_idx,
                    })
                end,
            })
        end
    end

    -- "Search other X-Rays" button when others exist
    -- Skip when caller already performed cross-section search (e.g., "Look up in X-Ray")
    local other_count = not skip_cross_search and self:_countOtherXrays() or 0
    if other_count > 0 then
        local captured_query = query
        table.insert(items, {
            text = T(_("Search other X-Rays (%1)"), other_count),
            bold = true,
            separator = true,
            callback = function()
                self_ref:_showCrossXrayResults(captured_query)
            end,
        })
    end

    local title = T(_("Results for \"%1\" (%2)"), query, #results)
    self:navigateForward(title, items)
end

return Search
