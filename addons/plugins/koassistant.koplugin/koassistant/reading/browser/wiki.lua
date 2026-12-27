local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local XrayParser = require("koassistant_xray_parser")

local Wiki = {}

function Wiki:chatAboutItem(detail_text)
    local Dialogs = require("koassistant_dialogs")  -- Lazy to avoid circular dep
    -- Refresh config from settings so provider/model changes since browser opened take effect
    if self.metadata.plugin and self.metadata.plugin.updateConfigFromSettings then
        self.metadata.plugin:updateConfigFromSettings()
    end
    -- Shallow-copy config and features to avoid mutating shared metadata
    local orig_config = self.metadata.configuration
    local config = {}
    for k, v in pairs(orig_config) do config[k] = v end
    config.features = {}
    for k, v in pairs(orig_config.features or {}) do config.features[k] = v end
    -- Clear context flags for highlight context (matches main.lua highlight pattern)
    config.features.is_general_context = nil
    config.features.is_book_context = nil
    config.features.is_multi_book_context = nil
    -- Keep book_metadata — the dialog uses it for book context (title/author) and chat saving
    -- Clear stale selection data - the "highlight" is AI-generated, not a real book selection,
    -- so "Save to Note" must be disabled (prevents saving to a random prior highlight position)
    config.features.selection_data = nil
    -- Set X-Ray chat pseudo-context flag (consumed once by showChatGPTDialog)
    -- Action filtering is now handled by the xray_chat input context sorting
    config.features._xray_chat_context = true
    config.features._hide_artifacts = true
    -- When no book is open, exclude actions that need document data (text extraction, annotations)
    if not self.ui or not self.ui.document then
        config.features._exclude_action_flags = {"use_book_text", "use_annotations"}
    end

    -- Pass X-Ray source framing as context prefix (injected before action prompt, not into text)
    local framing
    if self.scope then
        framing = "(Note: The following is from a Section X-Ray analysis of \"" .. (self.scope.label or "") .. "\" (" .. (self.scope.page_summary or "") .. "), not the referenced work itself.)"
    elseif not self.metadata.full_document and self.metadata.progress then
        framing = "(Note: The following is from an analysis of the work, not the referenced work itself. The analysis was done at " .. self.metadata.progress .. " progress.)"
    else
        framing = "(Note: The following is from an analysis of the work, not the referenced work itself.)"
    end
    config.features._xray_context_prefix = framing

    Dialogs.showChatGPTDialog(self.ui, detail_text, config, nil, self.metadata.plugin)
end

--- Generate an AI Wiki entry for an X-Ray item
--- @param item table The X-Ray item
--- @param category_key string The X-Ray category
--- @param title string Display title for re-opening detail view
--- @param source string|nil Source context for navigation
--- @param nav_context table|nil Navigation context for back/forward
function Wiki:runWikiForItem(item, category_key, title, source, nav_context)
    local Dialogs = require("koassistant_dialogs")
    local Actions = require("prompts/actions")
    local ActionCache = require("koassistant_action_cache")

    local wiki_action = Actions.highlight.wiki
    if not wiki_action then return end

    local item_name = item.name or item.term or ""
    local file = self.metadata.book_file
    if not file then return end

    -- Refresh config from settings (same pattern as chatAboutItem)
    if self.metadata.plugin and self.metadata.plugin.updateConfigFromSettings then
        self.metadata.plugin:updateConfigFromSettings()
    end
    local orig_config = self.metadata.configuration
    local config = {}
    for k, v in pairs(orig_config) do config[k] = v end
    config.features = {}
    for k, v in pairs(orig_config.features or {}) do config.features[k] = v end
    -- Clear context flags for highlight context (wiki uses item name as highlighted_text)
    config.features.is_general_context = nil
    config.features.is_book_context = nil
    config.features.is_multi_book_context = nil

    -- Set item description as disambiguation context (consumed by _forced_surrounding_context)
    config.features._forced_surrounding_context = XrayParser.formatItemDetail(item, category_key)

    local book_metadata = config.features.book_metadata
    local self_ref = self

    Dialogs.executeActionForResult(wiki_action, item_name, self.ui, config, self.metadata.plugin, book_metadata,
        function(result, metadata)
            -- Close stale item detail viewer (buttons reflect pre-generation state)
            if self_ref._detail_viewer then
                UIManager:close(self_ref._detail_viewer)
                self_ref._detail_viewer = nil
            end
            if result then
                ActionCache.setWikiEntry(file, category_key, item_name, result, metadata)
                local cached = ActionCache.getWikiEntry(file, category_key, item_name)
                -- Re-open item detail (fresh "View AI Wiki" button) with wiki on top
                self_ref:showItemDetail(item, category_key, title, source, nav_context)
                self_ref:showWikiViewer(item, category_key, cached, title, source, nav_context)
            else
                -- Error case: re-open item detail view
                self_ref:showItemDetail(item, category_key, title, source, nav_context)
            end
        end
    )
end

--- Show a cached wiki entry in a simple viewer with Delete/Regenerate
--- @param item table The X-Ray item
--- @param category_key string The X-Ray category
--- @param cached table The cached wiki entry from ActionCache
--- @param title string Display title for re-opening detail view
--- @param source string|nil Source context for navigation
--- @param nav_context table|nil Navigation context for back/forward
function Wiki:showWikiViewer(item, category_key, cached, title, source, nav_context)
    local ChatGPTViewer = require("koassistant_chatgptviewer")
    local ActionCache = require("koassistant_action_cache")
    local item_name = item.name or item.term or ""
    local file = self.metadata.book_file
    local self_ref = self

    local wiki_key = ActionCache.WIKI_PREFIX .. category_key .. ":" .. item_name
    local wiki_viewer = ChatGPTViewer:new{
        title = T(_("AI Wiki: %1"), item_name),
        text = cached.result,
        simple_view = true,
        cache_type_name = _("AI Wiki"),
        on_regenerate = function()
            self_ref:runWikiForItem(item, category_key, title, source, nav_context)
        end,
        regenerate_label = _("Regenerate"),
        on_delete = function()
            ActionCache.clearWikiEntry(file, category_key, item_name)
            -- Close stale item detail viewer before re-opening with fresh button state
            if self_ref._detail_viewer then
                UIManager:close(self_ref._detail_viewer)
                self_ref._detail_viewer = nil
            end
            self_ref:showItemDetail(item, category_key, title, source, nav_context)
            UIManager:show(Notification:new{
                text = _("AI Wiki deleted"),
                timeout = 2,
            })
        end,
        _book_open = self.ui and self.ui.document ~= nil,
        _plugin = self.metadata.plugin,
        _artifact_file = file,
        _artifact_key = wiki_key,
        _artifact_book_title = self.metadata.title,
        _artifact_book_author = self.metadata.author,
        on_launch_chat = self.metadata.plugin and self.metadata.plugin._buildLaunchChatCallback
            and self.metadata.plugin:_buildLaunchChatCallback(file, self.metadata.title, self.metadata.author, cached.result, _("AI Wiki")) or nil,
    }
    UIManager:show(wiki_viewer)
end

return Wiki
