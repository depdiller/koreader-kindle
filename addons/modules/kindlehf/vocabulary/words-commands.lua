-- State stays on the owning VocabularyBuilderWidget across repaints.
-- Apply a new query or a deletion only after storage has accepted it.
return function(vbw, ports)
    local Words = ports.Words
    vbw._list_page = 1
    vbw._list_items = nil
    vbw._list_selected = {}
    vbw._list_items_per_page = nil
    vbw._list_pages = 1

    local function applyList(widget, list)
        widget._search_query, widget._list_items = list.query, list.items
        widget._list_page, widget._list_selected = list.page, list.selected
    end

    function vbw:_setWordsSearch(query, dialog)
        local status, result = Words.search(self._search_query, query, ports.getWords)
        if not status then
            self:_searchFailed(result)
            return
        end
        if dialog then ports.close(dialog) end
        if status == "no_matches" then
            self:_showNoMatchingWords(query)
        elseif status == "applied" then
            applyList(self, result)
            self:_populateItems()
        end
    end

    function vbw:_populateListView()
        local list = {
            query = self._search_query, items = self._list_items,
            page = self._list_page, selected = self._list_selected,
        }
        local status, due = Words.load(list, ports.summary, ports.getWords)
        applyList(self, list)
        if status == "ready" then
            self:_renderList(due)
        else
            self:_showListStatus(status)
        end
    end

    function vbw:_selectAll()
        if not self._list_items then return end
        for _, item in ipairs(self._list_items) do self._list_selected[item.id] = true end
        self:_populateItems()
    end

    function vbw:_clearSelection()
        self._list_selected = {}
        self:_populateItems()
    end

    function vbw:_toggleListSelection(item)
        Words.toggle(self._list_selected, item.id)
        local ok, err = pcall(self._populateItems, self)
        if not ok then ports.warn("Vocab anki: toggle selection error:", err) end
    end

    function vbw:_deleteSelectedItems()
        local ids = Words.selectedIds(self._list_selected)
        if #ids == 0 then return end
        self:_confirmDelete(#ids, function()
            if not ports.deleteCards(ids) then return end
            self._list_selected = {}
            self._list_items = nil
            self._review:clear()
            local ok, err = pcall(self._populateItems, self)
            if not ok then ports.warn("Vocab anki: delete refresh error:", err) end
            return true
        end)
    end
end
