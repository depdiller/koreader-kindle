local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local XrayParser = require("koassistant_xray_parser")

local Chapters = require("koassistant.reading.browser.chapters")
local Coverage = require("koassistant.reading.chapters.coverage")

local function prepare(self, xray_data, metadata, ui, on_delete)
    -- Reopening the same X-Ray can reuse the reader, document and metadata.
    self._opening = {}
    local picker = self._search_picker
    self._search_picker = nil
    if picker and UIManager:isWidgetShown(picker) then UIManager:close(picker) end

    self.xray_data = xray_data
    self.metadata = metadata
    self.ui = ui
    self.on_delete = on_delete
    self.nav_stack = {}
    -- Consent covers repeated selections in this browser visit only.
    self._mentions_spoiler_warned = nil
    self._scope_reveal_warned = nil
    -- Widgets to close when launching book text search (e.g., dictionary popup, cross-section results)
    self._cleanup_widgets = metadata._cleanup_widgets

    -- Compute X-Ray coverage page for spoiler gating
    -- Text-matching features (Mentions, Chapter Appearances) gate to max(coverage, reading),
    -- so chapters the reader has physically read OR the X-Ray has analyzed are never spoiler-gated.
    local info = ui and ui.document and ui.document.info
    self.coverage_page, self.is_complete = Coverage.fromMetadata(metadata, info and info.number_of_pages)
    self.scope = metadata.scope
    if self.scope then
        self.scope_start = self.scope.start_page
        self.scope_end = self.scope.end_page
    end

    -- Build update callback from plugin reference (works from all call sites)
    self.on_update = nil
    self.on_update_full = nil
    self.on_update_to_100 = nil
    if not self.scope and metadata.plugin and ui and ui.document then
        local plugin_ref = metadata.plugin
        self.on_update = function()
            local action = plugin_ref.action_service:getAction("book", "xray")
            if action then
                if plugin_ref:_checkRequirements(action) then return end
                plugin_ref:_executeBookLevelActionDirect(action, "xray")
            end
        end
        self.on_update_full = function()
            local action = plugin_ref.action_service:getAction("book", "xray")
            if action then
                if plugin_ref:_checkRequirements(action) then return end
                plugin_ref:_executeBookLevelActionDirect(action, "xray", { full_document = true })
            end
        end
        self.on_update_to_100 = function()
            local action = plugin_ref.action_service:getAction("book", "xray")
            if action then
                if plugin_ref:_checkRequirements(action) then return end
                plugin_ref:_executeBookLevelActionDirect(action, "xray", { update_to_full = true })
            end
        end
    end

    -- Merge user-defined search terms into item aliases
    if metadata.book_file then
        local ActionCache = require("koassistant_action_cache")
        local user_aliases = ActionCache.getUserAliases(metadata.book_file)
        if next(user_aliases) then
            XrayParser.mergeUserAliases(self.xray_data, user_aliases)
        end
    end

    -- Warn if reading position is outside active hidden flow
    if ui and ui.document and ui.document.hasHiddenFlows
            and ui.document:hasHiddenFlows() then
        local current_page = Chapters.page(ui)
        if ui.document:getPageFlow(current_page) ~= 0 then
            UIManager:show(Notification:new{
                text = _("Position is outside the active hidden flow"),
            })
        end
    end
end

return prepare
