local ActionMenu = require("koassistant_ui.action_menu")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local XrayParser = require("koassistant_xray_parser")

local Aliases = {}

--- Show dialog to add a custom search term for an item
--- Unified edit dialog for search terms: add, remove user terms, ignore/restore AI terms
--- @param item table The item data
--- @param category_key string The category key
--- @param item_title string Display title for refreshing detail view
--- @param source table|nil Navigation source for back-button chain
--- @param nav_context table|nil Category navigation context (preserved for detail view)
function Aliases:editSearchTerms(item, category_key, item_title, source, nav_context)
    local ActionCache = require("koassistant_action_cache")
    local item_name = XrayParser.getItemName(item, category_key)
    local self_ref = self

    -- Load stored user edits
    local all_data = ActionCache.getUserAliases(self.metadata.book_file)
    local user_entry = all_data[item_name] or { add = {}, ignore = {} }
    local user_add = user_entry.add or {}
    local user_ignore = user_entry.ignore or {}

    -- Build lookup sets for classification
    local add_set = {}
    for _idx, a in ipairs(user_add) do add_set[a:lower()] = true end
    local ignore_set = {}
    for _idx, a in ipairs(user_ignore) do ignore_set[a:lower()] = true end

    -- Current in-memory aliases (post-merge: includes user-added, excludes ignored)
    local current_aliases = type(item.aliases) == "table" and item.aliases
        or (item.aliases and { item.aliases } or {})

    local buttons = {}
    local dialog
    local function addTerm(alias, action, label, confirmation_title, confirm_text)
        local row = #buttons + 1
        local function apply()
            UIManager:close(dialog)
            self_ref:_editSearchTermAction(item, category_key, item_title, source,
                item_name, alias, action, nav_context)
        end
        buttons[row] = {{
            text = label,
            callback = function()
                local text = dialog.buttontable.buttons_layout[row][1].label_widget
                if text.line_with_ellipsis or (text.isTruncated and text:isTruncated()) then
                    local confirmation = TextViewer:new{
                        title = confirmation_title,
                        text = alias,
                        show_menu = false,
                        buttons_table = { {
                            { text = _("Cancel"), callback = function() ActionMenu.close(dialog) end },
                            { text = confirm_text, callback = apply },
                        } },
                    }
                    ActionMenu.show(dialog, confirmation)
                else
                    apply()
                end
            end,
        }}
    end

    for _idx, alias in ipairs(current_aliases) do
        if add_set[alias:lower()] then
            addTerm(alias, "remove", T(_("Remove \"%1\""), alias), _("Remove search term?"), _("Remove"))
        else
            addTerm(alias, "ignore", T(_("Ignore \"%1\""), alias), _("Ignore search term?"), _("Ignore"))
        end
    end
    for _idx, alias in ipairs(user_ignore) do
        addTerm(alias, "restore", T(_("Restore \"%1\" (ignored)"), alias), _("Restore search term?"), _("Restore"))
    end

    -- Add new + Close row
    table.insert(buttons, {
        {
            text = _("Add new"),
            callback = function()
                UIManager:close(dialog)
                self_ref:_addSearchTermInput(item, category_key, item_title, source, item_name, nav_context)
            end,
        },
        {
            text = _("Close"),
            id = "close",
            callback = function()
                UIManager:close(dialog)
                -- Detail viewer already refreshed by each action; just close the dialog
            end,
        },
    })

    dialog = ActionMenu.titledDialog{
        title = T(_("Search terms for \"%1\""), item_name),
        buttons = buttons,
    }
    ActionMenu.show(self._detail_viewer, dialog)
end

--- Handle add/remove/ignore/restore actions on search terms
--- @param item table The item data
--- @param category_key string The category key
--- @param item_title string Display title
--- @param source table|nil Navigation source
--- @param item_name string The item display name (storage key)
--- @param alias string The alias being acted on
--- @param action string "remove"|"ignore"|"restore"
--- @param nav_context table|nil Category navigation context
function Aliases:_editSearchTermAction(item, category_key, item_title, source, item_name, alias, action, nav_context)
    local ActionCache = require("koassistant_action_cache")
    local all_data = ActionCache.getUserAliases(self.metadata.book_file)
    local entry = all_data[item_name] or { add = {}, ignore = {} }
    entry.add = entry.add or {}
    entry.ignore = entry.ignore or {}
    local alias_lower = alias:lower()

    if action == "remove" then
        -- Remove user-added alias from storage
        for i = #entry.add, 1, -1 do
            if entry.add[i]:lower() == alias_lower then
                table.remove(entry.add, i)
            end
        end
        -- Remove from in-memory
        if type(item.aliases) == "table" then
            for i = #item.aliases, 1, -1 do
                if item.aliases[i]:lower() == alias_lower then
                    table.remove(item.aliases, i)
                end
            end
        end

    elseif action == "ignore" then
        -- Add to ignore list (if not already there)
        local already = false
        for _idx, ign in ipairs(entry.ignore) do
            if ign:lower() == alias_lower then already = true; break end
        end
        if not already then
            table.insert(entry.ignore, alias)
        end
        -- Remove from in-memory
        if type(item.aliases) == "table" then
            for i = #item.aliases, 1, -1 do
                if item.aliases[i]:lower() == alias_lower then
                    table.remove(item.aliases, i)
                end
            end
        end

    elseif action == "restore" then
        -- Remove from ignore list
        for i = #entry.ignore, 1, -1 do
            if entry.ignore[i]:lower() == alias_lower then
                table.remove(entry.ignore, i)
            end
        end
        -- Add back to in-memory aliases
        if type(item.aliases) ~= "table" then
            item.aliases = item.aliases and { item.aliases } or {}
        end
        table.insert(item.aliases, alias)
    end

    -- Save
    all_data[item_name] = entry
    ActionCache.setUserAliases(self.metadata.book_file, all_data)

    -- Clear distribution cache (forces recount)
    if self._dist_cache then
        self._dist_cache[tostring(item)] = nil
    end

    -- Refresh item detail underneath to reflect updated search terms
    if self._detail_viewer then
        UIManager:close(self._detail_viewer)
        self._detail_viewer = nil
    end
    self:showItemDetail(item, category_key, item_title, source, nav_context)

    -- Re-open edit dialog to reflect changes
    self:editSearchTerms(item, category_key, item_title, source, nav_context)
end

return Aliases
