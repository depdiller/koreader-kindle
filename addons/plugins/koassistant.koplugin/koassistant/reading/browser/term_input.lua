local ActionMenu = require("koassistant_ui.action_menu")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template

local TermInput = {}

function TermInput:_addSearchTermInput(item, category_key, item_title, source, item_name, nav_context)
    local ActionCache = require("koassistant_action_cache")
    local self_ref = self

    local input_dialog
    input_dialog = InputDialog:new{
        title = T(_("Add search term for \"%1\""), item_name),
        input = "",
        input_hint = _("Enter alternate name or spelling"),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(input_dialog)
                        -- Re-open edit dialog
                        self_ref:editSearchTerms(item, category_key, item_title, source, nav_context)
                    end,
                },
                {
                    text = _("Add"),
                    is_enter_default = true,
                    callback = function()
                        local new_alias = input_dialog:getInputText()
                        UIManager:close(input_dialog)
                        if not new_alias or new_alias:match("^%s*$") then
                            self_ref:editSearchTerms(item, category_key, item_title, source, nav_context)
                            return
                        end
                        new_alias = new_alias:match("^%s*(.-)%s*$")  -- trim

                        -- Load and check duplicates across all terms
                        local all_data = ActionCache.getUserAliases(self_ref.metadata.book_file)
                        local entry = all_data[item_name] or { add = {}, ignore = {} }
                        entry.add = entry.add or {}
                        entry.ignore = entry.ignore or {}
                        local new_lower = new_alias:lower()

                        -- Check existing aliases (both AI and user)
                        local current = type(item.aliases) == "table" and item.aliases or {}
                        for _idx, alias in ipairs(current) do
                            if alias:lower() == new_lower then
                                UIManager:show(InfoMessage:new{
                                    text = _("This search term already exists."),
                                    timeout = 2,
                                })
                                self_ref:editSearchTerms(item, category_key, item_title, source, nav_context)
                                return
                            end
                        end

                        -- Remove from ignore if it was previously ignored
                        for i = #entry.ignore, 1, -1 do
                            if entry.ignore[i]:lower() == new_lower then
                                table.remove(entry.ignore, i)
                            end
                        end

                        -- Save to storage
                        table.insert(entry.add, new_alias)
                        all_data[item_name] = entry
                        ActionCache.setUserAliases(self_ref.metadata.book_file, all_data)

                        -- Update in-memory
                        if type(item.aliases) ~= "table" then
                            item.aliases = item.aliases and { item.aliases } or {}
                        end
                        table.insert(item.aliases, new_alias)

                        -- Clear distribution cache
                        if self_ref._dist_cache then
                            self_ref._dist_cache[tostring(item)] = nil
                        end

                        -- Refresh item detail underneath to reflect new search term
                        if self_ref._detail_viewer then
                            UIManager:close(self_ref._detail_viewer)
                            self_ref._detail_viewer = nil
                        end
                        self_ref:showItemDetail(item, category_key, item_title, source, nav_context)

                        UIManager:show(Notification:new{
                            text = T(_("Added \"%1\""), new_alias),
                        })
                        -- Re-open edit dialog
                        self_ref:editSearchTerms(item, category_key, item_title, source, nav_context)
                    end,
                },
            },
        },
    }
    ActionMenu.show(self._detail_viewer, input_dialog)
    input_dialog:onShowKeyboard()
end

return TermInput
