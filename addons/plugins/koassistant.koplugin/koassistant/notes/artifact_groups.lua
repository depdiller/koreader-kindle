local ActionCache = require("koassistant_action_cache")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local _ = require("koassistant_gettext")

local Groups = {}

local function sectionButtons(self, sections, doc_path, doc_title, AskGPT, excluded_key, on_select, name)
    local self_ref = self
    local buttons = {}
    for _idx, sec in ipairs(sections) do
        if sec.key ~= excluded_key then
            local captured = sec
            local label = captured.label or captured.key
            local doc = AskGPT and AskGPT.ui and AskGPT.ui.document
            local page_info = captured.data and ActionCache.reconvertPageSummary(captured.data, doc) or ""
            local display = page_info ~= "" and (label .. " (" .. page_info .. ")") or label
            table.insert(buttons, {{
                text = display,
                callback = function()
                    if self_ref._section_group_dialog then
                        UIManager:close(self_ref._section_group_dialog)
                    end
                    if on_select then on_select() end
                    AskGPT:showCacheViewer({
                        name = name(label),
                        key = captured.key, data = captured.data,
                        book_title = doc_title, file = doc_path })
                end,
            }})
        end
    end
    return buttons
end

--- Show popup listing individual section X-Rays from a group entry
--- @param sections table Array from getSectionXrays()
--- @param doc_path string Document file path
--- @param doc_title string Document title
--- @param AskGPT table Plugin instance for opening viewers
--- @param excluded_key string|nil Section key to exclude from listing
--- @param on_select function|nil Called when an item is selected (to close parent popups)
function Groups:_showSectionXrayGroupPopup(sections, doc_path, doc_title, AskGPT, excluded_key, on_select)
    local buttons = sectionButtons(self, sections, doc_path, doc_title, AskGPT, excluded_key, on_select,
        function(label) return label end)

    if #buttons == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No Section X-Rays available."),
            timeout = 3,
        })
        return
    end

    self:_showPicker("_section_group_dialog", _("View Section X-Rays"), buttons, true)
end

--- Show popup listing individual section entries from a generic (non-X-Ray) section group.
--- @param sections table Array of { key, label, data } section entries
--- @param doc_path string Document file path
--- @param doc_title string|nil Document title
--- @param AskGPT table Plugin instance for viewer
--- @param section_type string Section type key (e.g., "summary", "recap")
--- @param excluded_key string|nil Key to exclude
--- @param on_select function|nil Called when an item is selected (to close parent popups)
function Groups:_showSectionGroupPopup(sections, doc_path, doc_title, AskGPT, section_type, excluded_key, on_select)
    local type_label = ActionCache.SECTION_TYPE_LABELS[section_type] or section_type
    local buttons = sectionButtons(self, sections, doc_path, doc_title, AskGPT, excluded_key, on_select,
        function(label) return T(_("Section %1: %2"), type_label, label) end)

    if #buttons == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No sections available."),
            timeout = 3,
        })
        return
    end

    local group_title = ActionCache.SECTION_GROUP_NAMES[section_type]
        or (section_type .. " sections")
    self:_showPicker("_section_group_dialog", group_title, buttons, true)
end

--- Show popup listing individual wiki entries from a group entry (artifact browser context)
--- @param wiki_entries table Array of wiki entries
--- @param doc_path string Document file path
--- @param AskGPT table|nil Plugin instance for artifact cross-navigation
--- @param doc_title string|nil Document title
--- @param on_select function|nil Called when an item is selected (to close parent popups)
function Groups:_showWikiGroupPopup(wiki_entries, doc_path, AskGPT, doc_title, on_select)
    local ChatGPTViewer = require("koassistant_chatgptviewer")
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
                if on_select then on_select() end
                local viewer = ChatGPTViewer:new{
                    title = T(_("AI Wiki: %1"), captured.label),
                    sent_book_sources = captured.data.sent_book_sources,
                    text = captured.data.result,
                    simple_view = true,
                    cache_type_name = _("AI Wiki"),
                    on_delete = function()
                        local deleted = ActionCache.clear(doc_path, captured.key)
                        UIManager:show(Notification:new{
                            text = deleted and _("AI Wiki deleted") or _("Failed to clear action cache."),
                            timeout = 2,
                        })
                    end,
                    _plugin = AskGPT,
                    _artifact_file = doc_path,
                    _artifact_key = captured.key,
                    _book_open = (AskGPT and AskGPT.ui and AskGPT.ui.document ~= nil),
                    _artifact_book_title = doc_title,
                    on_launch_chat = AskGPT and AskGPT._buildLaunchChatCallback
                        and AskGPT:_buildLaunchChatCallback(doc_path, doc_title, nil, captured.data.result, _("AI Wiki")) or nil,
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

    self:_showPicker("_wiki_group_dialog", _("AI Wiki Entries"), buttons, true)
end

return Groups
