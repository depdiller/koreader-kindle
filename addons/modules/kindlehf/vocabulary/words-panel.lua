local logger = require("logger")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local Font = require("ui/font")
local TextBoxWidget = require("ui/widget/textboxwidget")
local InputDialog = require("ui/widget/inputdialog")
local Notification = require("ui/widget/notification")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local _ = require("gettext")
local T = require("ffi/util").template
local Windows = require("vocab_windows")
local Ownership = require("kindle_dialog_ownership")
local Layout = require("kindle_action_layout")
local list_word_face = Font:getFace("cfont", 18)
local touchTarget = Layout.target

-- All input and confirmation dialogs belong to their Words window.
return function(vbw)
    function vbw:_showNoMatchingWords(query)
        local dialog
        local function changeSearch()
            UIManager:close(dialog)
            self:_showWordsSearch(query)
        end
        dialog = ButtonDialog:new{
            title = _("No matching words"),
            use_info_style = false,
            width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.74),
            buttons = {{
                { id = "clear_search", text = _("Clear search"), font_bold = false,
                    height = touchTarget(), callback = function()
                        self:_setWordsSearch(nil, dialog)
                    end },
                { id = "edit_search", text = _("Edit search"), font_bold = true,
                    height = touchTarget(), callback = changeSearch },
            }},
        }
        dialog:addWidget(TextBoxWidget:new{
            not_focusable = true,
            text = query:gsub("[\r\n]+", " "), face = list_word_face,
            width = dialog:getAddedWidgetAvailableWidth(),
            height = 2 * math.floor(list_word_face.size * 1.3 + 0.5),
            height_adjust = true, height_overflow_show_ellipsis = true,
            auto_para_direction = true,
        })
        Windows.show(self, dialog)
    end

    function vbw:_showWordsSearch(draft)
        local dialog
        dialog = InputDialog:new{
            title = _("Search words"), input = draft or self._search_query or "",
            buttons = {{
                { id = "close", text = _("Cancel"), font_bold = false, callback = function() UIManager:close(dialog) end },
                { text = _("Search"), is_enter_default = true, callback = function()
                    self:_setWordsSearch(dialog:getInputText(), dialog)
                end },
            }},
        }
        Windows.show(self, dialog)
        dialog:onShowKeyboard()
    end

    -- Bind both callbacks to this dialog. A retained button must not act on a
    -- later input dialog, even if the same Words window is shown again.
    function vbw:_showPageInput(ignore_first_hold_release)
        if self._view_mode ~= "list" or not Ownership.isActive(self) then return end
        local dialog
        local function current()
            return self._words_page_input == dialog and Ownership.isActive(dialog)
        end
        local function close()
            if current() then UIManager:close(dialog) end
        end
        dialog = InputDialog:new{
            title = _("Enter page number"), input_type = "number",
            input_hint = string.format("(1 - %s)", self._list_pages),
            buttons = {{
                { id = "close", text = _("Cancel"), callback = close },
                { text = _("Go to page"), is_enter_default = true, callback = function()
                    if not current() then return end
                    local input = dialog:getInputText()
                    if input == "" then return end
                    local page = tonumber(input)
                    if self._view_mode == "list" and Ownership.isActive(self)
                            and page and page % 1 == 0 and page >= 1 and page <= self._list_pages then
                        self:goToPage(page)
                    end
                    close()
                end },
            }},
        }
        Windows.show(self, dialog, "_words_page_input")
        if current() then dialog:onShowKeyboard(ignore_first_hold_release) end
    end

    function vbw:_searchFailed(problem)
        logger.warn("Vocab Words: unable to search", problem)
        UIManager:show(Notification:new{ text = _("Couldn’t load your cards") })
    end

    function vbw:_showListStatus(status)
        if status == "error" then
            self:_showState(_("Couldn’t load your cards"), nil, {{ _("Retry"), function() self:reloadItems() end }})
        elseif status == "empty" then
            self:_showState(_("No saved words yet"), _("Look up a word while reading and choose Add to Vocabulary."),
                {{ _("Return"), function() self:onClose() end }})
        elseif status == "filtered" then
            self:_showState(_("No words in these books"), nil, {
                { _("Filter books"), function() self:onShowFilter() end },
            })
        end
    end

    function vbw:_confirmDelete(count, remove)
        Windows.confirm(self, ConfirmBox:new{
            text = T(_.ngettext("Delete %1 selected card?", "Delete %1 selected cards?", count), count),
            ok_text = _("Delete"),
            ok_callback = function()
                if not remove() then return end
                UIManager:show(Notification:new{
                    text = T(_.ngettext("%1 card deleted.", "%1 cards deleted.", count), count),
                })
            end,
        })
    end
end
