-- Keep this entry point as the owner of the chat window and reader-note callbacks.
local plugin_dir = debug.getinfo(1, "S").source:sub(2):match("^(.*[/])") or ""
local ChatGPTViewer = require("koassistant.viewer.window")(plugin_dir)
local Active = require("koassistant.viewer.active")
local ActionMenu = require("koassistant_ui.action_menu")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local logger = require("logger")
local showContentPicker = require("koassistant.viewer.picker").content

function ChatGPTViewer:_cancelPendingScroll()
  if self._pending_scroll then
    UIManager:unschedule(self._pending_scroll)
    self._pending_scroll = nil
  end
end

function ChatGPTViewer:onCloseWidget()
  self:_cancelPendingScroll()
  local parent = self._vocabulary_parent
  Active.restoreParent(self, ChatGPTViewer)
  if self._reply_dialog then
    UIManager:close(self._reply_dialog)
  end
  if self._request_failure_dialog then
    UIManager:close(self._request_failure_dialog)
  end
  ActionMenu.close(self)
  if parent and parent.refreshVocabularyAction and UIManager:isWidgetShown(parent) then
    parent:refreshVocabularyAction()
  end
  UIManager:setDirty(nil, function()
    return "ui", self.frame.dimen
  end)
end

-- Internal function to handle rotation/resize recreation
-- Called by both onSetRotationMode and onScreenResize
function ChatGPTViewer:_handleScreenChange()
  if not self._recreate_func then
    return false
  end

  -- The upper result still needs this viewer as its return target.
  if Active.deferIfCovered(self, ChatGPTViewer) then return true end

  -- Prevent double recreation if both events fire
  if self._recreating then
    return true
  end
  self._pending_screen_change = nil
  self._recreating = true

  -- Capture current state before closing
  local state = self:captureState()

  -- Keep the conversation owner while the window is off screen. A reply
  -- can complete before the new window is laid out.
  UIManager:close(self)
  UIManager:scheduleIn(0.2, function()
    self._recreate_func(state, self)
    self._recreating = nil
  end)

  return true
end

-- Handle screen rotation by recreating the viewer with new dimensions
-- This preserves state (text, scroll position, settings) across rotation
function ChatGPTViewer:onSetRotationMode(rotation)
  return self:_handleScreenChange()
end

-- Alternative handler for screen resize events (some KOReader builds use this)
function ChatGPTViewer:onScreenResize(dimen)
  return self:_handleScreenChange()
end

function ChatGPTViewer:saveToNote(anchor, parent)
  -- Save AI response as a note on the highlighted text
  if not self.selection_data then
    UIManager:show(Notification:new{
      text = _("No highlight selection data available"),
      timeout = 2,
    })
    return
  end

  -- Get ReaderUI instance
  local ReaderUI = require("apps/reader/readerui")
  local reader_ui = ReaderUI.instance
  if not reader_ui or not reader_ui.document or not reader_ui.highlight then
    UIManager:show(Notification:new{
      text = _("No document open"),
      timeout = 2,
    })
    return
  end

  local document = reader_ui.document
  local document_path = self.configuration and self.configuration.document_path
  local function hasOriginalDocument()
    if ReaderUI.instance == reader_ui and reader_ui.document == document
        and (not document_path or document.file == document_path) then
      return true
    end
    UIManager:show(Notification:new{
      text = _("The original book is no longer open"),
      timeout = 2,
    })
  end
  if not hasOriginalDocument() then return end

  local history = self._message_history or self.original_history
  if not history then
    UIManager:show(Notification:new{
      text = _("No response to save"),
      timeout = 2,
    })
    return
  end

  -- Get note content based on settings
  local features = self.configuration and self.configuration.features or {}
  local content
  if features.minimal_buttons then
    -- Dictionary/compact view: use dictionary-specific setting
    content = features.dictionary_note_content or "response"
    if content == "global" then
      content = features.note_content or "qa"
    end
  elseif self.translate_view then
    content = features.translate_note_content or "response"
    if content == "global" then
      content = features.note_content or "qa"
    end
  else
    content = features.note_content or "qa"
  end
  local style = features.export_style or "markdown"

  -- For dictionary/compact view: DON'T extend to sentence (word-only highlight)
  -- For translate/highlight: extend to sentence (existing behavior)
  local extend_to_sentence = not features.minimal_buttons

  -- Helper to perform the save
  local function doSave(selected_content)
    if not hasOriginalDocument() then return end
    local Export = require("koassistant_export")
    local book_metadata = features.book_metadata
    local books_info = features.is_multi_book_context and features.books_info or nil
    local data = Export.fromHistory(history, self.original_highlighted_text, book_metadata, books_info)
    local note_text = Export.format(data, selected_content, style)

    if note_text == "" then
      UIManager:show(Notification:new{
        text = _("No response to save"),
        timeout = 2,
      })
      return
    end

    -- Close translate view before opening note editor (so note editor appears on top of book)
    local owner = self
    if self.translate_view then
      UIManager:close(self)
      owner = reader_ui
    end

    local highlight = reader_ui.highlight
    local ok, index
    if highlight.saveBookNote then
      ok, index = pcall(highlight.saveBookNote, highlight, self.selection_data, extend_to_sentence)
    else
      local previous = highlight.selected_text
      highlight.selected_text = self.selection_data
      ok, index = pcall(highlight.saveHighlight, highlight, extend_to_sentence)
      highlight.selected_text = previous
    end
    if ok and index then
      highlight:editNote(index, true, note_text, owner)
    else
      if not ok then logger.warn("KOAssistant: failed to create book note", index) end
      UIManager:show(Notification:new{ text = _("Could not create the book note"), timeout = 2 })
    end
  end

  if content == "ask" then
    showContentPicker(self, anchor or "save_to_note", _("Note Content"), self.translate_view, doSave, parent)
  else
    ActionMenu.close(self)
    doSave(content)
  end
end

return ChatGPTViewer
