local ActionMenu = require("koassistant_ui.action_menu")
local ButtonDialog = require("ui/widget/buttondialog")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

local Selection = require("koassistant.reading.picker.selection")

local Options = {}

-- Filter definitions: id, display text, match function
local FILTERS = {
    { id = "all",          text = _("All") },
    { id = "reading",      text = _("Reading") },
    { id = "on_hold",      text = _("On Hold") },
    { id = "finished",     text = _("Finished") },
    { id = "finished_75",  text = _("Finished 75%+") },
}

--- Get display text for active filter
--- @param filter_id string Filter identifier
--- @return string
local function getFilterText(filter_id)
    for _idx, filter in ipairs(FILTERS) do
        if filter.id == filter_id then return filter.text end
    end
    return _("All")
end

--- Build the title string with filter and selection count
--- @param filter_id string Active filter id
--- @param selected_count number Number of selected books
--- @return string
function Options.title(filter_id, selected_count)
    local filter_text = getFilterText(filter_id)
    return T(_("History: %1 (%2 selected)"), filter_text, selected_count)
end

--- Show picker options menu (hamburger)
--- @param menu userdata The Menu widget
--- @param entries table Full array of book entries (unfiltered)
--- @param selected table Hash of selected file paths
--- @param confirm_callback function Called to confirm selection
function Options:_showPickerOptions(menu, entries, selected, confirm_callback)
    local self_ref = self
    local cur_count = Selection.count(selected)
    local counts = Selection.counts(entries, self._search_string, FILTERS)
    local dialog
    dialog = ButtonDialog:new{
        buttons = {
            {{ text = T(_("Confirm Selection (%1)"), cur_count),
               enabled = cur_count >= 2,
               align = "left",
               callback = function()
                UIManager:close(dialog)
                confirm_callback()
            end }},
            {{ text = _("Filter…"),
               align = "left",
               callback = function()
                UIManager:close(dialog)
                self_ref:_showFilterMenu(menu, entries, selected, counts)
            end }},
            {{ text = self._search_string and T(_("Search: \"%1\""), self._search_string) or _("Search…"),
               align = "left",
               callback = function()
                UIManager:close(dialog)
                self_ref:_showSearchDialog(menu, entries, selected)
            end }},
            {{ text = _("Select All Visible"), align = "left", callback = function()
                UIManager:close(dialog)
                local filtered = Selection.filter(entries, self_ref._filter, self_ref._search_string)
                for _idx, entry in ipairs(filtered) do
                    if not selected[entry.file] then
                        selected[entry.file] = true
                    end
                end
                self_ref:_refresh(menu, entries, selected)
            end }},
            {{ text = _("Clear Selection"), align = "left", callback = function()
                UIManager:close(dialog)
                for k, _v in pairs(selected) do
                    selected[k] = nil
                end
                self_ref:_refresh(menu, entries, selected)
            end }},
        },
        shrink_unneeded_width = true,
    }
    ActionMenu.showTitleMenu(menu, dialog)
end

--- Show filter selection menu
--- @param menu userdata The Menu widget
--- @param entries table Full array of book entries
--- @param selected table Hash of selected file paths
--- @param counts table Map of filter_id → count
function Options:_showFilterMenu(menu, entries, selected, counts)
    local self_ref = self
    local buttons = {}
    for _idx, filter in ipairs(FILTERS) do
        local is_active = self._filter == filter.id
        local label = T("%1 (%2)", filter.text, counts[filter.id])
        if is_active then
            label = label .. "  \u{2713}"
        end
        table.insert(buttons, {{ text = label,
            align = "left",
            callback = function()
                UIManager:close(self_ref._filter_dialog)
                self_ref._filter_dialog = nil
                self_ref._filter = filter.id
                self_ref:_refresh(menu, entries, selected)
            end,
        }})
    end
    -- Clear search option (if search is active)
    if self._search_string then
        table.insert(buttons, {{ text = _("Clear search"),
            align = "left",
            callback = function()
                UIManager:close(self_ref._filter_dialog)
                self_ref._filter_dialog = nil
                self_ref._search_string = nil
                self_ref:_refresh(menu, entries, selected)
            end,
        }})
    end
    local dialog = ButtonDialog:new{
        title = _("Filter by status"),
        buttons = buttons,
        shrink_unneeded_width = true,
    }
    self._filter_dialog = dialog
    ActionMenu.showTitleMenu(menu, dialog)
end

--- Show search input dialog
--- @param menu userdata The Menu widget
--- @param entries table Full array of book entries
--- @param selected table Hash of selected file paths
function Options:_showSearchDialog(menu, entries, selected)
    local self_ref = self
    local InputDialog = require("ui/widget/inputdialog")
    local search_dialog
    search_dialog = InputDialog:new{
        title = _("Search by title or author"),
        input = self._search_string or "",
        buttons = {{
            {
                text = _("Cancel"),
                id = "close",
                callback = function()
                    UIManager:close(search_dialog)
                end,
            },
            {
                text = _("Clear"),
                callback = function()
                    UIManager:close(search_dialog)
                    self_ref._search_string = nil
                    self_ref:_refresh(menu, entries, selected)
                end,
            },
            {
                text = _("Search"),
                is_enter_default = true,
                callback = function()
                    local input = search_dialog:getInputText()
                    UIManager:close(search_dialog)
                    if input and input ~= "" then
                        self_ref._search_string = input:lower()
                    else
                        self_ref._search_string = nil
                    end
                    self_ref:_refresh(menu, entries, selected)
                end,
            },
        }},
    }
    UIManager:show(search_dialog)
    search_dialog:onShowKeyboard()
end

return Options
