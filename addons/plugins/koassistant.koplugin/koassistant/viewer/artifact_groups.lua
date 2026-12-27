local ButtonDialog = require("ui/widget/buttondialog")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

local Groups = {}

function Groups.wiki(self, captured, ChatGPTViewer)
    -- Show wiki sub-popup; close parent viewer when opening a wiki entry
    local wiki_buttons = {}
    for _idx2, wiki in ipairs(captured.data) do
      local cap_wiki = wiki
      table.insert(wiki_buttons, {{
        text = cap_wiki.label,
        callback = function()
          UIManager:close(self._wiki_group_dialog)
          UIManager:close(self._artifacts_dialog)
          self:onClose()
          local viewer = ChatGPTViewer:new{
            title = T(_("AI Wiki: %1"), cap_wiki.label),
            text = cap_wiki.data.result,
            sent_book_sources = cap_wiki.data.sent_book_sources,
            simple_view = true,
            cache_type_name = _("AI Wiki"),
            on_delete = function()
              local ac = require("koassistant_action_cache")
              ac.clear(self._artifact_file, cap_wiki.key)
              UIManager:show(Notification:new{
                text = _("AI Wiki deleted"),
                timeout = 2,
              })
            end,
            _book_open = self._book_open,
            _plugin = self._plugin,
            _artifact_file = self._artifact_file,
            _artifact_key = cap_wiki.key,
            _artifact_book_title = self._artifact_book_title,
            _artifact_book_author = self._artifact_book_author,
          }
          UIManager:show(viewer)
        end,
      }})
    end
    if #wiki_buttons > 0 then
      self._wiki_group_dialog = ButtonDialog:new{
        title = _("AI Wiki Entries"),
        buttons = wiki_buttons,
      }
      UIManager:show(self._wiki_group_dialog)
    end
end

function Groups.pinned(self, captured, ChatGPTViewer)
    -- Show pinned sub-popup (inline viewer, same pattern as wiki group)
    local pin_buttons = {}
    for _idx2, pin in ipairs(captured.data) do
      local cap_pin = pin
      local pin_label = cap_pin.name or cap_pin.action_text or _("Pinned")
      table.insert(pin_buttons, {{
        text = pin_label,
        callback = function()
          UIManager:close(self._pinned_group_dialog)
          UIManager:close(self._artifacts_dialog)
          self:onClose()
          local display_name = cap_pin.name or cap_pin.action_text or _("Pinned")
          local info_parts = {}
          if cap_pin.action_text and cap_pin.action_text ~= "" then
              table.insert(info_parts, _("Action") .. ": " .. cap_pin.action_text)
          end
          if cap_pin.model and cap_pin.model ~= "" then
              table.insert(info_parts, _("Model") .. ": " .. cap_pin.model)
          end
          if cap_pin.timestamp and cap_pin.timestamp > 0 then
              table.insert(info_parts, _("Pinned") .. ": " .. os.date("%B %d, %Y", cap_pin.timestamp))
          end
          if cap_pin.user_prompt and cap_pin.user_prompt ~= "" then
              local preview = cap_pin.user_prompt:sub(1, 200)
              if #cap_pin.user_prompt > 200 then preview = preview .. "..." end
              table.insert(info_parts, _("Prompt") .. ": " .. preview)
          end
          local PinnedManager = require("koassistant_pinned_manager")
          local viewer = ChatGPTViewer:new{
              title = display_name .. " (" .. _("Pinned") .. ")",
              text = cap_pin.result or "",
              simple_view = true,
              cache_type_name = _("pinned artifact"),
              cache_metadata = {
                  cache_type = "pinned",
                  book_title = cap_pin.book_title,
                  book_author = cap_pin.book_author,
                  model = cap_pin.model,
                  timestamp = cap_pin.timestamp,
              },
              _info_text = #info_parts > 0 and table.concat(info_parts, "\n") or nil,
              on_delete = function()
                  PinnedManager.removePin(self._artifact_file, cap_pin.id)
                  UIManager:show(Notification:new{
                      text = _("Pinned artifact removed"),
                      timeout = 2,
                  })
              end,
              _book_open = self._book_open,
              _plugin = self._plugin,
              _artifact_file = self._artifact_file,
              _artifact_key = "pinned:" .. (cap_pin.id or ""),
              _artifact_book_title = self._artifact_book_title,
              _artifact_book_author = self._artifact_book_author,
          }
          UIManager:show(viewer)
        end,
      }})
    end
    if #pin_buttons > 0 then
      self._pinned_group_dialog = ButtonDialog:new{
        title = _("Pinned Artifacts"),
        buttons = pin_buttons,
      }
      UIManager:show(self._pinned_group_dialog)
    end
end

return Groups
