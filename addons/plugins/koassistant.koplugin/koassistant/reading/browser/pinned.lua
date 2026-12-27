local ButtonDialog = require("ui/widget/buttondialog")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

local Pinned = {}

function Pinned:_showPinnedGroupPopup(pinned_entries)
    local ChatGPTViewer = require("koassistant_chatgptviewer")
    local PinnedManager = require("koassistant_pinned_manager")
    local book_file = self.metadata.book_file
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
                if self_ref._artifacts_dialog then
                    UIManager:close(self_ref._artifacts_dialog)
                end
                local display_name = captured.name or captured.action_text or _("Pinned")
                local info_parts = {}
                if captured.action_text and captured.action_text ~= "" then
                    table.insert(info_parts, _("Action") .. ": " .. captured.action_text)
                end
                if captured.model and captured.model ~= "" then
                    table.insert(info_parts, _("Model") .. ": " .. captured.model)
                end
                if captured.timestamp and captured.timestamp > 0 then
                    table.insert(info_parts, _("Pinned") .. ": " .. os.date("%B %d, %Y", captured.timestamp))
                end
                if captured.user_prompt and captured.user_prompt ~= "" then
                    local preview = captured.user_prompt:sub(1, 200)
                    if #captured.user_prompt > 200 then preview = preview .. "..." end
                    table.insert(info_parts, _("Prompt") .. ": " .. preview)
                end
                local viewer = ChatGPTViewer:new{
                    title = display_name .. " (" .. _("Pinned") .. ")",
                    text = captured.result or "",
                    sent_book_sources = captured.sent_book_sources,
                    simple_view = true,
                    cache_type_name = _("pinned artifact"),
                    cache_metadata = {
                        cache_type = "pinned",
                        book_title = captured.book_title,
                        book_author = captured.book_author,
                        model = captured.model,
                        timestamp = captured.timestamp,
                    },
                    _info_text = #info_parts > 0 and table.concat(info_parts, "\n") or nil,
                    on_delete = function()
                        PinnedManager.removePin(book_file, captured.id)
                        UIManager:show(Notification:new{
                            text = _("Pinned artifact removed"),
                            timeout = 2,
                        })
                    end,
                    _book_open = self_ref.ui and self_ref.ui.document ~= nil,
                    _plugin = self_ref.metadata.plugin,
                    _artifact_file = book_file,
                    _artifact_key = "pinned:" .. (captured.id or ""),
                    _artifact_book_title = self_ref.metadata.title,
                    _artifact_book_author = self_ref.metadata.author,
                    on_launch_chat = self_ref.metadata.plugin and self_ref.metadata.plugin._buildLaunchChatCallback
                        and self_ref.metadata.plugin:_buildLaunchChatCallback(book_file, self_ref.metadata.title, self_ref.metadata.author, captured.result, captured.action_text or _("Pinned")) or nil,
                }
                UIManager:show(viewer)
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

    self._pinned_group_dialog = ButtonDialog:new{
        title = _("Pinned Artifacts"),
        buttons = buttons,
    }
    UIManager:show(self._pinned_group_dialog)
end

-- Show popup listing other cached artifacts (for 2+ artifacts)
function Pinned:_showOtherArtifacts(available)
    if not available or #available == 0 then return end

    local self_ref = self
    local buttons = {}
    for _idx, art in ipairs(available) do
        local captured = art
        local label = captured.name
        table.insert(buttons, {{
            text = label,
            callback = function()
                if not (captured.is_section_group or captured.is_wiki_group or captured.is_pinned_group) then
                    if self_ref._artifacts_dialog then
                        UIManager:close(self_ref._artifacts_dialog)
                    end
                end
                self_ref:_openArtifact(captured)
            end,
        }})
    end

    self._artifacts_dialog = ButtonDialog:new{
        title = _("Other Artifacts"),
        buttons = buttons,
    }
    UIManager:show(self._artifacts_dialog)
end

return Pinned
