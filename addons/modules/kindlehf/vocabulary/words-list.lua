local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local Font = require("ui/font")
local Size = require("ui/size")
local Geom = require("ui/geometry")
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local CenterContainer = require("ui/widget/container/centercontainer")
local LineWidget = require("ui/widget/linewidget")
local VerticalSpan = require("ui/widget/verticalspan")
local _ = require("gettext")
local T = require("ffi/util").template
local Layout = require("kindle_action_layout")
local list_word_face = Font:getFace("cfont", 18)
local list_info_face = Font:getFace("cfont", 14)
local touchTarget = Layout.target

-- Measurements and widget construction for a loaded page of Words.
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
            due = Words.due(item, ports.now()),
            selected = self._list_selected[item.id] == true,
            open = function() ports.openCardById(item.id, self, self.ui, self) end,
            toggle = function() self:_toggleListSelection(item) end,
        }
    end

    local function appendRows(self, idx_start, idx_end)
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
    end

    local function padFooter(self, n_rows)
        local footer_h = self._action_btn_h + ports.strip.rule_height + Size.padding.default
        if self._list_pages > 1 then footer_h = footer_h + Size.padding.default + self._nav_row_h end

        local rows_h = n_rows * self._list_row_height + math.max(0, n_rows - 1) * self._list_sep_height
        local total_content_h = self._float_h - self._title_height - touchTarget() - ports.strip.rule_height
        local filler_h = math.max(0, total_content_h - rows_h - footer_h)
        if filler_h > 0 then
            table.insert(self.main_content, VerticalSpan:new{ width = filler_h })
        end
    end

    local function appendActions(self, due)
        local selected_count = Words.selectionCount(self._list_selected)
        if selected_count > 0 then
            self:_appendButtons({
                { _("Delete"), function() self:_deleteSelectedItems() end },
                { _("Clear selection"), function() self:_clearSelection() end, detail = T(_("%1 selected"), selected_count) },
            }, self._action_btn_h)
        else
            self:_appendButtons({
                { _("Start review"), function() self:_startReview() end, true,
                    detail = T(_.ngettext("%1 card due", "%1 cards due", due), due) },
            }, self._action_btn_h)
        end
    end

    function vbw:_renderList(due)
        local idx_start, idx_end
        self._list_pages, self._list_page, idx_start, idx_end = self:_setupListLayout()

        local search_label = self._search_query and _("Search active") or _("Search words")
        self:_appendButtons({
            { search_label, function() self:_showWordsSearch() end, self._search_query ~= nil },
            { _("Filter books"), function() self:onShowFilter() end },
        }, touchTarget(), true)

        appendRows(self, idx_start, idx_end)
        padFooter(self, idx_end - idx_start + 1)
        appendActions(self, due)
        self:_showOverlayFooter(false)
        self.pages = self._list_pages
        self.show_page = self._list_page
        if self._list_pages > 1 then ports.appendPager(self, ports.strip) end
        table.insert(self.main_content, VerticalSpan:new{ width = Size.padding.default })
        self.title_bar:setTitle(T(_("Words (%1)"), #self._list_items), true)
        UIManager:setDirty(self, function() return "ui", self.dimen end)
    end
end
