local _ = require("koassistant_gettext")
local XrayParser = require("koassistant_xray_parser")

local addConnections = require("koassistant_ui.xray_connections")
local Occurrences = require("koassistant.reading.parser.occurrences")

local function addSearch(self, buttons_rows, item, category_key, title, source, nav_context, currentViewer)
    local self_ref = self
    local menu = self.menu
    -- Book locations and search terms for searchable categories.
    if not Occurrences.excluded[category_key] then
        local search_row = {}
        local dist_item_name = XrayParser.getItemName(item, category_key)
        table.insert(search_row, {
            text = _("Appearances"),
            callback = function()
                if not self_ref:_ownsMenu(menu) or self_ref._detail_viewer ~= currentViewer() then return end
                if self_ref.ui and self_ref.ui.document then
                    -- Don't close viewer here; it stays visible as a loading screen
                    -- while distribution computes, then closes in _buildDistributionView
                    self_ref:showItemDistribution(item, category_key, dist_item_name, {
                        source = source,
                        nav_context = nav_context,
                        dismiss_viewer = currentViewer(),
                    })
                else
                    self_ref:_showReaderRequired({
                        category_key = category_key,
                        item_name = dist_item_name,
                    })
                end
            end,
        })
        -- AI Wiki button (generates/views per-item encyclopedia entry)
        if self.metadata.plugin and self.metadata.configuration and self.metadata.book_file then
            local ActionCache = require("koassistant_action_cache")
            local item_name = item.name or item.term or ""
            local wiki_cached = ActionCache.getWikiEntry(self.metadata.book_file, category_key, item_name)
            table.insert(search_row, {
                text = wiki_cached and _("View AI Wiki") or _("AI Wiki"),
                callback = function()
                    if wiki_cached then
                        self_ref:showWikiViewer(item, category_key, wiki_cached, title, source, nav_context)
                    else
                        self_ref:runWikiForItem(item, category_key, title, source, nav_context)
                    end
                end,
            })
        end
        if self.metadata.book_file then
            table.insert(search_row, {
                text = _("Edit Search Terms"),
                callback = function()
                    self_ref:editSearchTerms(item, category_key, title, source, nav_context)
                end,
            })
        end
        if #search_row > 0 then
            table.insert(buttons_rows, search_row)
        end
    end
end

local function addReferences(self, buttons_rows, item, category_key, title, source, nav_context, currentViewer, button_height)
    local self_ref = self
    -- Resolve references into tappable cross-category navigation buttons
    if self.xray_data then
        -- Characters/key_figures: resolve connections (other characters/items)
        -- Other categories: resolve references or characters field
        local names_list
        local has_connections = category_key == "characters" or category_key == "key_figures"
            or category_key == "referenced_works"
        if has_connections then
            names_list = item.connections
        else
            names_list = item.references or item.characters
        end
        if type(names_list) == "string" and names_list ~= "" then
            names_list = { names_list }
        end
        if type(names_list) == "table" and #names_list > 0 then
            -- breadcrumb: short name for trail display (from connection nav_context if available)
            local breadcrumb_name
            if nav_context and nav_context.entries and nav_context.entries[nav_context.index] then
                breadcrumb_name = nav_context.entries[nav_context.index].button_text
            end
            local current_source = {
                item = item,
                category_key = category_key,
                title = title,
                breadcrumb = breadcrumb_name,
                source = source,  -- Preserve chain for deep back-navigation
                nav_context = nav_context,  -- Preserve prev/next navigation for back-button
            }
            -- Resolve all connections first for nav_context
            local conn_entries = {}
            for _idx, name_str in ipairs(names_list) do
                local resolved = XrayParser.resolveConnection(self.xray_data, name_str)
                if resolved and resolved.item ~= item then  -- Skip self-references
                    table.insert(conn_entries, {
                        item = resolved.item,
                        category_key = resolved.category_key,
                        name = resolved.item.name or resolved.item.term
                            or resolved.item.event or _("Details"),
                        button_text = resolved.name_portion,
                    })
                end
            end
            local connection_buttons = {}
            for conn_idx, entry in ipairs(conn_entries) do
                local captured_idx = conn_idx
                connection_buttons[conn_idx] = {
                    id = "connection_" .. conn_idx,
                    text = entry.button_text,
                    height = button_height,
                    font_bold = false,
                    callback = function()
                        currentViewer():onClose()
                        self_ref:showItemDetail(entry.item, entry.category_key, entry.name, current_source, {
                            entries = conn_entries, index = captured_idx,
                            source = current_source,
                        })
                    end,
                }
            end
            addConnections(buttons_rows, connection_buttons, has_connections, currentViewer)
        end
    end
end

return { search = addSearch, references = addReferences }
