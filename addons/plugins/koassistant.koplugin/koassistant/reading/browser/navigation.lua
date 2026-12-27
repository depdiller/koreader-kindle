local XrayParser = require("koassistant_xray_parser")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template

local Navigation = {}

-- A library X-Ray has no document. In a reader the instance AND its path
-- must still match the opening, including when a file is reopened in place.
function Navigation.ownsOpening(self, opening)
    if not opening or self._opening ~= opening or not rawequal(self.ui, opening.ui) then return false end
    local document = self.ui and self.ui.document
    return rawequal(document, opening.document) and (not document or document.file == opening.file)
end

function Navigation.ownsMenu(self, menu)
    return menu and self.menu == menu and self:_ownsOpening(self._opening)
end

-- A menu is reused when navigating between lists. Wrap newly built rows once,
-- before they can be tapped. Returning to a saved list reuses its callbacks.
function Navigation.bindRows(self, items)
    local menu = self.menu
    for _, row in ipairs(items) do
        local callback = row.callback
        if callback then
            row.callback = function(...)
                if self:_ownsMenu(menu) and menu.item_table == items then return callback(...) end
            end
        end
    end
end

--- Build the main title for the browser
--- @return string title
function Navigation:buildMainTitle()
    if self.scope then
        return T(_("X-Ray § %1"), self.scope.label)
    end
    local title = "X-Ray"
    if self.metadata.progress then
        title = title .. " (" .. self.metadata.progress .. ")"
    end
    return title
end

function Navigation:showBookSource(sources)
    local ChatGPTViewer = require("koassistant_chatgptviewer")
    local menu = self.menu
    local viewer
    viewer = ChatGPTViewer.showRequestOptions(nil, nil, nil, {
        compact = true, sent_sources = sources,
        reopen = function()
            if self.menu ~= menu or not UIManager:isWidgetShown(menu) then return end
            UIManager:close(viewer)
            return self:showBookSource(sources)
        end,
    })
    self._source_viewer = viewer
    viewer.onSetRotationMode = menu.onSetRotationMode
    viewer.active_widgets = menu.active_widgets
    local on_close = viewer.onCloseWidget
    viewer.onCloseWidget = function(widget)
        if self._source_viewer == widget then self._source_viewer = nil end
        on_close(widget)
    end
    return viewer
end

--- Navigate forward: push current state and switch to new items
--- @param title string New menu title
--- @param items table New menu items
function Navigation:navigateForward(title, items, focus_idx)
    if not self.menu then return end

    -- Save current state
    table.insert(self.nav_stack, {
        title = self.current_title,
        items = self.menu.item_table,
    })
    self.current_title = title

    -- Add to paths so back arrow becomes enabled via updatePageInfo
    table.insert(self.menu.paths, true)
    self:_bindRows(items)
    self.menu:switchItemTable(title, items, focus_idx)
end

--- Navigate back: pop state and restore, or close if at root
function Navigation:navigateBack()
    if not self.menu then return end

    if #self.nav_stack == 0 then
        -- At root level — close the browser
        UIManager:close(self.menu)
        return
    end

    local prev = table.remove(self.nav_stack)
    self.current_title = prev.title

    -- Remove from paths so back arrow disables when we reach root
    table.remove(self.menu.paths)
    if #self.nav_stack == 0 then
        -- Back at root — rebuild to reflect any new artifacts (wiki, pins)
        local fresh_items = self:buildCategoryItems()
        self:_bindRows(fresh_items)
        self.menu:switchItemTable(self:buildMainTitle(), fresh_items, -1)
    else
        self.menu:switchItemTable(prev.title, prev.items)
    end

    -- Reopen item detail TextViewer if distribution was entered from one
    if prev.reopen_detail then
        local d = prev.reopen_detail
        local nav_ctx = d.nav_context
        -- Reconstruct nav_context if not provided (e.g. search return flow)
        if not nav_ctx and self.xray_data and self.xray_data[d.category_key] then
            local cat_items = self.xray_data[d.category_key]
            for idx, cat_item in ipairs(cat_items) do
                if cat_item == d.item then
                    nav_ctx = { items = cat_items, index = idx, category_key = d.category_key }
                    break
                end
            end
        end
        self:showItemDetail(d.item, d.category_key, d.title, d.source, nav_ctx)
    end
end

-- Restore a file-browser position or a distribution after a text search.
-- Run synchronously to batch all menu updates into the same repaint.
function Navigation.restore(browser, target)
    local category = target.category_key
    local items = browser.xray_data[category]
    if not items then return end
    for _, item in ipairs(items) do
        if XrayParser.getItemName(item, category) == target.item_name then
            if target.open_distribution then
                -- Populate the back stack before opening the distribution.
                for _, cat in ipairs(XrayParser.getCategories(browser.xray_data)) do
                    if cat.key == category then
                        browser:showCategoryItems(cat)
                        break
                    end
                end
                browser:showItemDistribution(item, category, target.item_name)
            else
                browser:showItemDetail(item, category, target.item_name)
            end
            return
        end
    end
end

return Navigation
