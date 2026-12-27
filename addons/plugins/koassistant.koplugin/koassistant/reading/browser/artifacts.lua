local ButtonDialog = require("ui/widget/buttondialog")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template

local Artifacts = {}

function Artifacts:_getAvailableArtifacts()
    local book_file = self.metadata.book_file
    if not book_file then return {} end
    local ActionCache = require("koassistant_action_cache")
    -- Exclude current cache key: main _xray_cache or section key
    local exclude_key = "_xray_cache"
    if self.scope and self.scope.cache_key then
        exclude_key = self.scope.cache_key
    end
    local doc = self.ui and self.ui.document
    return ActionCache.getAvailableArtifactsWithPinned(book_file, exclude_key, doc)
end

-- Check if an artifact key would open another X-Ray browser
function Artifacts:_isXrayArtifact(art)
    if art.is_section_xray_group then return true end
    local ActionCache = require("koassistant_action_cache")
    return art.key == "_xray_cache"
        or (type(art.key) == "string"
            and art.key:sub(1, #ActionCache.SECTION_XRAY_PREFIX) == ActionCache.SECTION_XRAY_PREFIX)
end

-- Open a specific artifact viewer
function Artifacts:_openArtifact(art)
    local plugin = self.metadata.plugin
    if not plugin then return end
    local book_file = self.metadata.book_file
    local book_title = self.metadata.title or ""
    -- Close current browser before opening another X-Ray browser (prevents stacking)
    -- For section groups, defer closing until user picks a specific section
    if not art.is_section_xray_group and self:_isXrayArtifact(art) and self.menu then
        UIManager:close(self.menu)
    end
    if art.is_section_xray_group then
        self:_showSectionXrayGroupPopup(art.data, art._excluded_section_key)
    elseif art.is_section_group then
        local ArtifactBrowser = require("koassistant_artifact_browser")
        ArtifactBrowser:_showSectionGroupPopup(
            art.data, book_file, book_title, plugin,
            art.section_type, art._excluded_section_key)
    elseif art.is_wiki_group then
        self:_showWikiGroupPopup(art.data)
    elseif art.is_pinned_group then
        self:_showPinnedGroupPopup(art.data)
    elseif art.is_per_action then
        plugin:viewCachedAction(
            { text = art.name }, art.key, art.data,
            { file = book_file, book_title = book_title })
    else
        plugin:showCacheViewer({
            name = art.name, key = art.key, data = art.data,
            book_title = book_title, file = book_file })
    end
end

-- Show popup listing individual section X-Rays from a group entry
function Artifacts:_showSectionXrayGroupPopup(sections, excluded_key)
    local ActionCache = require("koassistant_action_cache")
    local plugin = self.metadata.plugin
    if not plugin then return end
    local book_file = self.metadata.book_file
    local book_title = self.metadata.title or ""
    local self_ref = self

    local buttons = {}
    for _idx, sec in ipairs(sections) do
        if sec.key ~= excluded_key then
            local captured = sec
            local label = captured.label or captured.key
            local sec_doc = self_ref.ui and self_ref.ui.document
            local page_info = captured.data and ActionCache.reconvertPageSummary(captured.data, sec_doc) or ""
            local display = page_info ~= "" and (label .. " (" .. page_info .. ")") or label
            table.insert(buttons, {{
                text = display,
                callback = function()
                    if self_ref._section_group_dialog then
                        UIManager:close(self_ref._section_group_dialog)
                    end
                    if self_ref._artifacts_dialog then
                        UIManager:close(self_ref._artifacts_dialog)
                    end
                    -- Close current browser before opening another (prevents stacking)
                    if self_ref.menu then
                        UIManager:close(self_ref.menu)
                    end
                    plugin:showCacheViewer({
                        name = label, key = captured.key, data = captured.data,
                        book_title = book_title, file = book_file })
                end,
            }})
        end
    end

    if #buttons == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No other Section X-Rays available."),
            timeout = 3,
        })
        return
    end

    self._section_group_dialog = ButtonDialog:new{
        title = _("View Section X-Rays"),
        buttons = buttons,
    }
    UIManager:show(self._section_group_dialog)
end

-- Show popup listing individual wiki entries from a group entry
function Artifacts:_showWikiGroupPopup(wiki_entries)
    local ChatGPTViewer = require("koassistant_chatgptviewer")
    local ActionCache = require("koassistant_action_cache")
    local book_file = self.metadata.book_file
    local self_ref = self

    local buttons = {}
    for _idx, wiki in ipairs(wiki_entries) do
        local captured = wiki
        table.insert(buttons, {{
            text = captured.label,
            callback = function()
                if self_ref._wiki_group_dialog then
                    UIManager:close(self_ref._wiki_group_dialog)
                end
                if self_ref._artifacts_dialog then
                    UIManager:close(self_ref._artifacts_dialog)
                end
                local viewer = ChatGPTViewer:new{
                    title = T(_("AI Wiki: %1"), captured.label),
                    sent_book_sources = captured.data.sent_book_sources,
                    text = captured.data.result,
                    simple_view = true,
                    cache_type_name = _("AI Wiki"),
                    on_delete = function()
                        ActionCache.clear(book_file, captured.key)
                        UIManager:show(Notification:new{
                            text = _("AI Wiki deleted"),
                            timeout = 2,
                        })
                    end,
                    _book_open = self_ref.ui and self_ref.ui.document ~= nil,
                    _plugin = self_ref.metadata.plugin,
                    _artifact_file = book_file,
                    _artifact_key = captured.key,
                    _artifact_book_title = self_ref.metadata.title,
                    _artifact_book_author = self_ref.metadata.author,
                    on_launch_chat = self_ref.metadata.plugin and self_ref.metadata.plugin._buildLaunchChatCallback
                        and self_ref.metadata.plugin:_buildLaunchChatCallback(book_file, self_ref.metadata.title, self_ref.metadata.author, captured.data.result, _("AI Wiki")) or nil,
                }
                UIManager:show(viewer)
            end,
        }})
    end

    if #buttons == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No AI Wiki entries available."),
            timeout = 3,
        })
        return
    end

    self._wiki_group_dialog = ButtonDialog:new{
        title = _("AI Wiki Entries"),
        buttons = buttons,
    }
    UIManager:show(self._wiki_group_dialog)
end

return Artifacts
