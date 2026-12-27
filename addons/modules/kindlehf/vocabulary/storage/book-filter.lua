local Device = require("device")
local InputDialog = require("ui/widget/inputdialog")
local SortWidget = require("ui/widget/sortwidget")
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local function bookRow(info, filters, onHold)
    local original_filter = info.filter
    return {
        id = info.id,
        text = info.name or "",
        callback = function()
            info.filter = not info.filter
            if info.filter == original_filter then
                filters[info.id] = nil
            else
                filters[info.id] = info.filter
            end
        end,
        checked_func = function() return info.filter end,
        hold_callback = onHold,
    }
end

-- SortWidget already binds Menu to ShowWidgetMenu. Footer buttons can also
-- receive focus, but only book rows implement the hold gesture.
local function showFocusedBook(widget)
    local row = widget:getFocusItem()
    if row and row.onHoldTouch then return row:onHoldTouch() end
    return true
end

return function(DB, vocabularyError, showBookMenu)
    local function onShowFilter(self)
        local ok, book_data = pcall(DB.selectBooks, DB)
        if not ok then
            vocabularyError(_("Unable to read Vocabulary."), book_data)
            return
        end
        local sort_items = {}
        local filters = {}
        local sort_widget
        local function onHold(sort_item, onSuccess)
            showBookMenu(sort_widget, sort_item, onSuccess)
        end
        for _, info in ipairs(book_data) do
            table.insert(sort_items, bookRow(info, filters, onHold))
        end
        sort_widget = SortWidget:new{
            title = _("Filter words from books"),
            item_table = sort_items,
            sort_disabled = true,
            onReturn = function(widget)
                if next(filters) then
                    local saved, err = pcall(DB.updateBookFilters, DB, filters)
                    if not saved then
                        vocabularyError(_("Unable to update the book filter."), err)
                        return true
                    end
                    self:reloadItems()
                end
                return widget:onClose()
            end,
            show_parent = self
        }
        if Device:hasKeys() and not Device:isTouchDevice() then
            sort_widget.onShowWidgetMenu = showFocusedBook
        end
        local windows = package.loaded.vocab_windows
        if windows then windows.show(self, sort_widget) else UIManager:show(sort_widget) end
    end

    local function showChangeBookTitleDialog(self, sort_item, onSuccess, owner)
        local dialog
        dialog = InputDialog:new {
            title = _("Change book title to:"),
            input = sort_item.text,
            buttons = {
                {
                    {
                        text = _("Cancel"),
                        id = "close",
                        callback = function()
                            UIManager:close(dialog)
                        end,
                    },
                    {
                        text = _("Change title"),
                        is_enter_default = true,
                        callback = function()
                            local new_book_title = dialog:getInputText()
                            if new_book_title == "" then return end
                            local ok, err = pcall(DB.changeBookTitle, DB, sort_item.id, new_book_title)
                            if not ok then
                                local message = tostring(err):find("UNIQUE constraint failed: title.name", 1, true)
                                    and _("Book title already in use.") or _("Unable to change the book title.")
                                vocabularyError(message, err)
                                return
                            end
                            sort_item.text = new_book_title
                            UIManager:close(dialog)
                            if onSuccess then onSuccess() end
                            self:reloadItems()
                        end,
                    },
                }
            },
        }
        local windows = package.loaded.vocab_windows
        if windows then windows.show(owner, dialog) else UIManager:show(dialog) end
        dialog:onShowKeyboard()
    end

    return onShowFilter, showChangeBookTitleDialog
end
