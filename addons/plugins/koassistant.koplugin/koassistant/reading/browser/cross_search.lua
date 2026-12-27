local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local XrayParser = require("koassistant_xray_parser")

local scheduleForMenu = require("koassistant.reading.browser.schedule")

local CrossSearch = {}

function CrossSearch:_showCrossXrayResults(query)
    local ActionCache = require("koassistant_action_cache")
    local book_file = self.metadata.book_file
    if not book_file then return end

    UIManager:show(Notification:new{
        text = _("Searching other X-Rays…"),
    })
    local self_ref = self
    scheduleForMenu(self_ref, 0.1, function()
        local doc = self_ref.ui and self_ref.ui.document
        local grouped = ActionCache.searchAllXrays(book_file, query, doc)

        -- Exclude current X-Ray from results
        local my_key = (self_ref.scope and self_ref.scope.cache_key) or "_xray_cache"
        local filtered = {}
        for _idx, group in ipairs(grouped) do
            if group.key ~= my_key then
                filtered[#filtered + 1] = group
            end
        end

        if #filtered == 0 then
            UIManager:show(InfoMessage:new{
                text = T(_("No results for \"%1\" in other X-Rays."), query),
                timeout = 3,
            })
            return
        end

        -- Build grouped results view
        local items = {}
        local total_results = 0
        for _idx, group in ipairs(filtered) do
            total_results = total_results + #group.results

            -- Section header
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
                separator = true,
                callback = function() end,
            })

            -- Result items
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
                table.insert(items, {
                    text = "  " .. item_name,
                    mandatory = match_label,
                    mandatory_dim = true,
                    callback = function()
                        self_ref:_openOtherXrayAtItem(captured_group, captured_result)
                    end,
                })
            end
        end

        local title = T(_("Other X-Rays: \"%1\" (%2 across %3)"),
            query, total_results, #filtered)
        self_ref:navigateForward(title, items)
    end)
end

return CrossSearch
