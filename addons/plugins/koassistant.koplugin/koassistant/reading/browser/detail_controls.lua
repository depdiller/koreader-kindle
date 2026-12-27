local BD = require("ui/bidi")
local _ = require("koassistant_gettext")
local XrayParser = require("koassistant_xray_parser")

local function controls(self, detail_text, source, nav_context, currentViewer)
    local self_ref = self
    -- Build navigation row: ← + nav buttons + [Chat about this]
    -- With category nav: ← ◀ ▶ [Chat]  (prev/next replace scroll buttons)
    -- Without nav:       ← ⇱ ⇲ [Chat]  (scroll top/bottom for long content)
    local row = {}
    local has_nav = nav_context and (
        (nav_context.items and #nav_context.items > 1) or
        (nav_context.entries and #nav_context.entries > 1))

    -- Back button: show source name when navigating from connections
    local mirrored = BD.mirroredUILayout()
    local back_text = mirrored and "→" or "←"
    if source then
        local back_name = source.breadcrumb or source.title
        if back_name and back_name ~= "" then back_text = back_text .. " " .. back_name end
    end
    table.insert(row, {
        id = "back",
        text = back_text,
        callback = function()
            local viewer = currentViewer()
            if viewer then viewer:onClose() end
            if source then
                self_ref:showItemDetail(source.item, source.category_key,
                    source.title, source.source, source.nav_context)
            end
        end,
    })

    -- Navigation closures for prev/next (used by buttons and page-turn keys)
    local navigatePrev, navigateNext
    if has_nav then
        local is_mixed = nav_context.entries ~= nil
        local nav_list = is_mixed and nav_context.entries or nav_context.items
        local nav_idx = nav_context.index
        local total = #nav_list
        local prev_idx = nav_idx > 1 and nav_idx - 1 or total
        local next_idx = nav_idx < total and nav_idx + 1 or 1
        local function open(index)
            local viewer = currentViewer()
            if viewer then viewer:onClose() end
            if is_mixed then
                local entry = nav_list[index]
                self_ref:showItemDetail(entry.item, entry.category_key, entry.name, nav_context.source, {
                    entries = nav_list, index = index,
                    source = nav_context.source,
                })
            else
                local item = nav_list[index]
                local name = XrayParser.getItemName(item, nav_context.category_key)
                self_ref:showItemDetail(item, nav_context.category_key, name, nil, {
                    items = nav_list, index = index,
                    category_key = nav_context.category_key, category_label = nav_context.category_label,
                })
            end
        end
        navigatePrev = function() open(prev_idx) end
        navigateNext = function() open(next_idx) end
        table.insert(row, { id = "prev", text = mirrored and "▶" or "◀", callback = navigatePrev })
        table.insert(row, { id = "next", text = mirrored and "◀" or "▶", callback = navigateNext })
    else
        table.insert(row, {
            text = "⇱",
            id = "top",
            callback = function()
                local viewer = currentViewer()
                if viewer then viewer.scroll_text_w:scrollToTop() end
            end,
        })
        table.insert(row, {
            text = "⇲",
            id = "bottom",
            callback = function()
                local viewer = currentViewer()
                if viewer then viewer.scroll_text_w:scrollToBottom() end
            end,
        })
    end

    if self.metadata.plugin and self.metadata.configuration then
        table.insert(row, {
            text = _("Chat about this"),
            callback = function()
                self_ref:chatAboutItem(detail_text)
            end,
        })
    end
    return row, navigatePrev, navigateNext
end

return controls
