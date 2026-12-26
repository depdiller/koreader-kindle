local logger = require("logger")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local BD = require("ui/bidi")
local Font = require("ui/font")
local Size = require("ui/size")
local Geom = require("ui/geometry")
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local CenterContainer = require("ui/widget/container/centercontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local LineWidget = require("ui/widget/linewidget")
local VerticalSpan = require("ui/widget/verticalspan")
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
local list_info_face = Font:getFace("cfont", 14)
local touchTarget = Layout.target

-- Search and selection state stays on the owning window across repaints.
return function(vbw, ports)
    local Words = ports.Words
    function vbw:_setupListLayout()
        local total_h = self._float_h - self._title_height - touchTarget() - ports.strip.rule_height
        local word_face = Font:getAdjustedFace(list_word_face, true)
        local due_face = Font:getAdjustedFace(list_info_face, true)
        local word_h = math.ceil(word_face.ftsize:getHeightAndAscender())
        local info_h = math.ceil(list_info_face.ftsize:getHeightAndAscender())
        local due_h = math.ceil(due_face.ftsize:getHeightAndAscender())
        local text_h = word_h + Screen:scaleBySize(2) + info_h + math.max(info_h, due_h)
        local row_h = math.max(Screen:scaleBySize(68), touchTarget(), text_h)
        local sep_h = Size.line.medium
        self._list_row_height = row_h
        self._list_sep_height = sep_h

        if not self._action_bar_h then
            local probe = Button:new{ text = "X", bordersize = 0, radius = 0, margin = 0 }
            self._action_btn_h = math.max(probe:getSize().h, touchTarget())
            probe:free()
            local nav_probe = Button:new{ icon = "chevron.right", bordersize = 0, radius = 0, width = Screen:scaleBySize(30) }
            local target_px = touchTarget()
            self._nav_button_w = math.min(math.max(Screen:scaleBySize(40), target_px), math.floor(self.item_width / 5))
            self._nav_row_h = math.max(nav_probe:getSize().h, target_px)
            nav_probe:free()
            self._action_bar_h = self._action_btn_h + ports.strip.rule_height + Size.padding.default + self._nav_row_h + Size.padding.default
        end
        local usable_h = total_h - self._action_bar_h
        self._list_items_per_page = math.max(1, math.floor(usable_h / (row_h + sep_h)))
        return Words.pageRange(#self._list_items, self._list_items_per_page, self._list_page)
    end

    function vbw:_buildListItem(item, content_w)
        return ports.WordsRow.new{
            width = content_w, height = self._list_row_height, check_width = touchTarget(),
            word = item.word, book_title = item.book_title, excerpt = item.excerpt,
            due = item.due_time and item.due_time <= os.time(),
            selected = self._list_selected[item.id] == true,
            open = function() ports.openCardById(item.id, self, self.ui, self) end,
            toggle = function() self:_toggleListSelection(item) end,
        }
    end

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

    local function applyList(widget, list)
        widget._search_query, widget._list_items = list.query, list.items
        widget._list_page, widget._list_selected = list.page, list.selected
    end

    function vbw:_setWordsSearch(query, dialog)
        local status, result = Words.search(self._search_query, query, ports.getWords)
        if not status then
            logger.warn("Vocab Words: unable to search", result)
            UIManager:show(Notification:new{ text = _("Couldn’t load your cards") })
            return
        end
        if dialog then UIManager:close(dialog) end
        if status == "no_matches" then
            self:_showNoMatchingWords(query)
        elseif status == "applied" then
            applyList(self, result)
            self:_populateItems()
        end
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

    function vbw:_populateListView()
        local list = {
            query = self._search_query, items = self._list_items,
            page = self._list_page, selected = self._list_selected,
        }
        local status, due = Words.load(list, ports.summary, ports.getWords)
        applyList(self, list)
        if status == "error" then
            self:_showState(_("Couldn’t load your cards"), nil, {{ _("Retry"), function() self:reloadItems() end }})
            return
        elseif status == "empty" then
            self:_showState(_("No saved words yet"), _("Look up a word while reading and choose Add to Vocabulary."),
                {{ _("Return"), function() self:onClose() end }})
            return
        elseif status == "filtered" then
            self:_showState(_("No words in these books"), nil, {
                { _("Filter books"), function() self:onShowFilter() end },
            })
            return
        end
        local idx_start, idx_end
        self._list_pages, self._list_page, idx_start, idx_end = self:_setupListLayout()

        local search_label = self._search_query and _("Search active") or _("Search words")
        self:_appendButtons({
            { search_label, function() self:_showWordsSearch() end, self._search_query ~= nil },
            { _("Filter books"), function() self:onShowFilter() end },
        }, touchTarget(), true)

        local content_w = self.item_width
        local center_w = self._float_w
        for idx = idx_start, idx_end do
            local item = self._list_items[idx]
            local row = self:_buildListItem(item, content_w)
            table.insert(self.main_content, CenterContainer:new{
                dimen = Geom:new{ w = center_w, h = self._list_row_height },
                row,
            })
            if idx < idx_end then
                table.insert(self.main_content, CenterContainer:new{
                    dimen = Geom:new{ w = center_w, h = self._list_sep_height },
                    LineWidget:new{
                        dimen = Geom:new{ w = content_w, h = self._list_sep_height },
                        background = Blitbuffer.COLOR_LIGHT_GRAY,
                    },
                })
            end
        end

        local selected_count = 0
        for _ in pairs(self._list_selected) do selected_count = selected_count + 1 end

        local footer_h = self._action_btn_h + ports.strip.rule_height + Size.padding.default
        if self._list_pages > 1 then footer_h = footer_h + Size.padding.default + self._nav_row_h end

        local n_rows = idx_end - idx_start + 1
        local rows_h = n_rows * self._list_row_height + math.max(0, n_rows - 1) * self._list_sep_height
        local total_content_h = self._float_h - self._title_height - touchTarget() - ports.strip.rule_height
        local filler_h = math.max(0, total_content_h - rows_h - footer_h)
        if filler_h > 0 then
            table.insert(self.main_content, VerticalSpan:new{ width = filler_h })
        end

        if selected_count > 0 then
            self:_appendButtons({
                { _("Delete"), function() self:_deleteSelectedItems() end },
                { _("Clear selection"), function()
                    self._list_selected = {}
                    self:_populateItems()
                end, detail = T(_("%1 selected"), selected_count) },
            }, self._action_btn_h)
        else
            self:_appendButtons({
                { _("Start review"), function() self:_startReview() end, true,
                    detail = T(_.ngettext("%1 card due", "%1 cards due", due), due) },
            }, self._action_btn_h)
        end

        -- Hide overlay footer entirely (line + buttons) so it doesn't overlap inline nav
        self:_showOverlayFooter(false)

        self.pages = self._list_pages
        self.show_page = self._list_page

        if self._list_pages > 1 then
            local nav_btn_w, nav_btn_h = self._nav_button_w, self._nav_row_h
            local nav_page_btn = Button:new{
                text = T(_("Page %1 of %2"), self._list_page, self._list_pages),
                bordersize = 0, radius = 0, margin = 0,
                width = content_w - 4 * nav_btn_w,
                height = nav_btn_h, padding_v = 0,
                text_font_face = "pgfont",
                text_font_bold = false,
                close_on_tap = true, -- Keep the native input button's no-flash tap.
                callback = function() self:_showPageInput() end,
                hold_callback = function() self:_showPageInput(true) end,
            }
            local chevron_left = "chevron.left"
            local chevron_right = "chevron.right"
            local chevron_first = "chevron.first"
            local chevron_last = "chevron.last"
            if BD.mirroredUILayout() then
                chevron_left, chevron_right = chevron_right, chevron_left
                chevron_first, chevron_last = chevron_last, chevron_first
            end
            local nav_first = Button:new{
                icon = chevron_first,
                width = nav_btn_w,
                height = nav_btn_h, padding_v = 0,
                bordersize = 0, radius = 0,
                enabled = self._list_page > 1,
                callback = function() self:goToPage(1) end,
            }
            local nav_prev = Button:new{
                icon = chevron_left,
                width = nav_btn_w,
                height = nav_btn_h, padding_v = 0,
                bordersize = 0, radius = 0,
                callback = function() self:prevPage() end,
            }
            local nav_next = Button:new{
                icon = chevron_right,
                width = nav_btn_w,
                height = nav_btn_h, padding_v = 0,
                bordersize = 0, radius = 0,
                callback = function() self:nextPage() end,
            }
            local nav_last = Button:new{
                icon = chevron_last,
                width = nav_btn_w,
                height = nav_btn_h, padding_v = 0,
                bordersize = 0, radius = 0,
                enabled = self._list_page < self._list_pages,
                callback = function() self:goToPage(self._list_pages) end,
            }
            table.insert(self.main_content, CenterContainer:new{
                dimen = Geom:new{ w = center_w, h = Size.padding.default },
                ports.strip.rule(content_w),
            })
            table.insert(self.main_content, CenterContainer:new{
                dimen = Geom:new{ w = center_w, h = self._nav_row_h },
                HorizontalGroup:new{ nav_first, nav_prev, nav_page_btn, nav_next, nav_last },
            })
        end
        table.insert(self.main_content, VerticalSpan:new{ width = Size.padding.default })

        -- Update title
        self.title_bar:setTitle(T(_("Words (%1)"), #self._list_items), true)

        UIManager:setDirty(self, function()
            return "ui", self.dimen
        end)
    end

    function vbw:_toggleListSelection(item)
        Words.toggle(self._list_selected, item.id)
        local ok, err = pcall(self._populateItems, self)
        if not ok then logger.warn("Vocab anki: toggle selection error:", err) end
    end

    function vbw:_deleteSelectedItems()
        local ids = Words.selectedIds(self._list_selected)
        if #ids == 0 then return end
        Windows.confirm(self, ConfirmBox:new{
            text = T(_.ngettext("Delete %1 selected card?", "Delete %1 selected cards?", #ids), #ids),
            ok_text = _("Delete"),
            ok_callback = function()
                if not ports.deleteCards(ids) then return end
                self._list_selected = {}
                self._list_items = nil
                self._review:clear()
                local ok2, err2 = pcall(self._populateItems, self)
                if not ok2 then logger.warn("Vocab anki: delete refresh error:", err2) end
                UIManager:show(Notification:new{
                    text = T(_.ngettext("%1 card deleted.", "%1 cards deleted.", #ids), #ids),
                })
            end,
        })
    end
end
