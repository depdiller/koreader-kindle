local Notification = require("ui/widget/notification")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

return function(ChatGPTViewer)
  -- Check if there's any reasoning content available to view
  function ChatGPTViewer:hasReasoningContent()
    if not self.original_history then
      return false
    end

    local entries = self.original_history:getReasoningEntries()
    return entries and #entries > 0
  end

  -- Show reasoning content in a viewer
  function ChatGPTViewer:showReasoningViewer()
    if not self.original_history then
      UIManager:show(Notification:new{
        text = _("No conversation history available"),
        timeout = 2,
      })
      return
    end

    local entries = self.original_history:getReasoningEntries()
    if not entries or #entries == 0 then
      UIManager:show(Notification:new{
        text = _("No reasoning content available"),
        timeout = 2,
      })
      return
    end

    -- Build the content to display
    local content_parts = {}
    local has_viewable_content = false

    for idx, entry in ipairs(entries) do
      table.insert(content_parts, string.format("--- Response #%d ---\n", entry.msg_num))

      if entry.requested_only then
        -- OpenAI: reasoning was requested but not exposed
        local effort = entry.effort and (" (" .. entry.effort .. ")") or ""
        table.insert(content_parts, string.format("Reasoning was requested%s but OpenAI does not expose reasoning content.\n", effort))
      elseif entry.has_content then
        -- Full reasoning content available
        table.insert(content_parts, entry.reasoning .. "\n")
        has_viewable_content = true
      else
        -- Legacy: reasoning was detected but content not captured (old streaming format)
        table.insert(content_parts, "Reasoning/thinking was used but content was not captured.\n(This message is from an older chat - new chats capture reasoning content)\n")
      end

      table.insert(content_parts, "\n")
    end

    local title = has_viewable_content and _("AI Reasoning") or _("Reasoning Status")

    local viewer = TextViewer:new{
      title = title,
      text = table.concat(content_parts),
      width = self.width,
      height = self.height,
    }

    UIManager:show(viewer)
  end
end
