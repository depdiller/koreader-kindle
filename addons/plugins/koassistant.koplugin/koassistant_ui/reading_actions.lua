local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local Device = require("device")

local _ = require("koassistant_gettext")

return function(ChatGPTViewer)
  function ChatGPTViewer:showPassageContext()
    local features = self.configuration.features
    return ChatGPTViewer.showRequestOptions(self.original_highlighted_text,
      features._compose_nearby_text or features._original_context, nil, {
        compact = true, owner = self, reopen = ChatGPTViewer.showPassageContext,
      })
  end

  function ChatGPTViewer:getSentBookTextAction()
    return {
      text = _("Book text sent") .. "…",
      id = "sent_book_text",
      enabled = true,
      callback = function() self:showSentBookText() end,
    }
  end

  function ChatGPTViewer:onShowSentBookText()
    self:showSentBookText()
    return true
  end

  function ChatGPTViewer:showSentBookText()
    local history = self._message_history or self.original_history
    local sources = self.sent_book_sources or (history and history:getBookSources())
    if not sources or #sources == 0 then return end
    return ChatGPTViewer.showRequestOptions(self.original_highlighted_text, nil, nil, {
      compact = true, owner = self, sent_sources = sources, reopen = ChatGPTViewer.showSentBookText,
    })
  end

  function ChatGPTViewer:getRegenerateAction()
    local selection = self.original_highlighted_text
    local nearby = (self.configuration.features or {})._original_context
    local has_nearby = ChatGPTViewer.hasNearbyText(selection, nearby)
    return {
      text = has_nearby and _("Regenerate…") or _("Regenerate"),
      id = "regenerate",
      enabled = self.configuration._rerun_action and selection and selection ~= "",
      callback = function()
        if has_nearby then self:showReadingRegenerate() else self:rerunAction() end
      end,
    }
  end

  function ChatGPTViewer:showReadingRegenerate()
    local config = self.configuration
    local features = config.features
    local history = self._message_history or self.original_history
    local nearby = features._original_context
    local was_sent = false
    for _, source in ipairs(history and history:getBookSources() or {}) do
      if source.kind == "nearby" then
        if not source.truncated then nearby = source.text end
        was_sent = true
        break
      end
    end
    if not history then
      was_sent = features.dictionary_context_mode ~= "none"
        and ChatGPTViewer.hasNearbyText(self.original_highlighted_text, features.dictionary_context)
    end
    return ChatGPTViewer.showRequestOptions(self.original_highlighted_text, nearby, nil, {
      compact = true,
      was_sent = was_sent,
      owner = self,
      reopen = ChatGPTViewer.showReadingRegenerate,
      regenerate = function(enabled)
        self:rerunAction(nil, function(request)
          ChatGPTViewer.setRequestNearby(request, nearby, enabled)
        end)
      end,
    })
  end

  function ChatGPTViewer:copyResponse()
    local history = self._message_history or self.original_history
    local messages = history and history:getMessages() or {}
    for i = #messages, 1, -1 do
      local message = messages[i]
      if message.role == "assistant" and type(message.content) == "string" then
        Device.input.setClipboardText(message.content)
        UIManager:show(Notification:new{ text = _("Copied"), timeout = 2 })
        return
      end
    end
  end

  function ChatGPTViewer:hasBookNoteAnchor()
    local selection = self.selection_data
    if not selection or selection.pos0 == nil or selection.pos1 == nil then return false end
    local reader = require("apps/reader/readerui").instance
    local path = self.configuration and self.configuration.document_path
    return path and reader and reader.document and reader.document.file == path and reader.highlight ~= nil
  end

  function ChatGPTViewer:getSaveDestinations()
    local buttons = {}
    if self:hasBookNoteAnchor() then
      buttons[#buttons + 1] = {
        text = _("Book note"),
        id = "book_note",
        opens_submenu = true,
        callback = function(anchor, parent) self:saveToNote(anchor, parent) end,
      }
    end
    local notebook = self:getNotebookAction()
    if notebook.enabled then buttons[#buttons + 1] = notebook end
    if self.save_callback then
      buttons[#buttons + 1] = { text = _("Chat History"), id = "save_chat", callback = function() self.save_callback(self) end }
    end
    return buttons
  end
end
