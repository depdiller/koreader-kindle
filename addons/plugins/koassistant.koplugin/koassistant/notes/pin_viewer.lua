local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local PinnedManager = require("koassistant_pinned_manager")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local PinList = require("koassistant.notes.pin_list")

local PinViewer = {}

local function infoText(entry)
    local info_parts = {}
    if entry.action_text and entry.action_text ~= "" then
        table.insert(info_parts, _("Action") .. ": " .. entry.action_text)
    end
    if entry.model and entry.model ~= "" then
        table.insert(info_parts, _("Model") .. ": " .. entry.model)
    end
    if entry.timestamp and entry.timestamp > 0 then
        table.insert(info_parts, _("Pinned") .. ": " .. os.date("%B %d, %Y", entry.timestamp))
    end
    if entry.user_prompt and entry.user_prompt ~= "" then
        local preview = entry.user_prompt:sub(1, 200)
        if #entry.user_prompt > 200 then preview = preview .. "..." end
        table.insert(info_parts, _("Prompt") .. ": " .. preview)
    end
    return #info_parts > 0 and table.concat(info_parts, "\n") or nil
end

local function remove(context_path, entry)
    PinnedManager.removePin(context_path, entry.id)
    UIManager:show(Notification:new{
        text = _("Pinned artifact removed"),
        timeout = 2,
    })
end

local function viewerOptions(entry, context_path, AskGPT, title, author)
    local display_name = entry.name or entry.action_text or _("Pinned")
    return {
        title = display_name .. " (" .. _("Pinned") .. ")",
        text = entry.result or "",
        simple_view = true,
        cache_type_name = _("pinned artifact"),
        cache_metadata = {
            cache_type = "pinned",
            book_title = entry.book_title,
            book_author = entry.book_author,
            model = entry.model,
            timestamp = entry.timestamp,
        },
        _info_text = infoText(entry),
        _artifact_file = context_path,
        _artifact_key = "pinned:" .. (entry.id or ""),
        _artifact_book_title = title,
        _artifact_book_author = author,
        _book_open = (AskGPT and AskGPT.ui and AskGPT.ui.document ~= nil),
        _plugin = AskGPT,
        on_launch_chat = AskGPT and AskGPT._buildLaunchChatCallback
            and AskGPT:_buildLaunchChatCallback(context_path, title, author, entry.result,
                entry.action_text or _("Pinned")) or nil,
    }
end

--- Show a pinned artifact in simple_view
--- @param entry table Pinned entry
--- @param context_path string Document path or special key
--- @param opts table|nil Config for refresh
function PinViewer:showPinnedViewer(entry, context_path, opts)
    local AskGPT = self:getAskGPTInstance()
    if not AskGPT then
        UIManager:show(InfoMessage:new{ text = _("Could not open viewer.") })
        return
    end

    local self_ref = self
    local ChatGPTViewer = require("koassistant_chatgptviewer")
    local options = viewerOptions(entry, context_path, AskGPT, entry.book_title, entry.book_author)
    options.sent_book_sources = entry.sent_book_sources
    options.on_delete = function()
        remove(context_path, entry)
        PinList.refresh(self_ref, context_path, opts)
        -- Refresh main browser if open
        if self_ref.current_menu then
            UIManager:close(self_ref.current_menu)
            self_ref.current_menu = nil
            self_ref:showArtifactBrowser(opts)
        end
    end
    UIManager:show(ChatGPTViewer:new(options))
end

--- Show popup listing individual pinned entries from a group entry (artifact selector context)
--- @param pinned_entries table Array of pinned entries
--- @param doc_path string Document file path
--- @param doc_title string Document title
--- @param on_select function|nil Called when an item is selected (to close parent popups)
function PinViewer:_showPinnedGroupPopup(pinned_entries, doc_path, doc_title, on_select)
    local ChatGPTViewer = require("koassistant_chatgptviewer")
    local AskGPT = self:getAskGPTInstance()
    local self_ref = self

    local buttons = {}
    for _idx, pin in ipairs(pinned_entries) do
        local captured = pin
        local label = captured.name or captured.action_text or _("Pinned")
        table.insert(buttons, {{
            text = label,
            callback = function()
                if self_ref._pinned_group_dialog then
                    UIManager:close(self_ref._pinned_group_dialog)
                end
                if on_select then on_select() end
                local options = viewerOptions(captured, doc_path, AskGPT, doc_title, nil)
                options.on_delete = function()
                    remove(doc_path, captured)
                end
                UIManager:show(ChatGPTViewer:new(options))
            end,
        }})
    end

    if #buttons == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No pinned artifacts available."),
            timeout = 3,
        })
        return
    end

    self:_showPicker("_pinned_group_dialog", _("Pinned Artifacts"), buttons, true)
end

return PinViewer
