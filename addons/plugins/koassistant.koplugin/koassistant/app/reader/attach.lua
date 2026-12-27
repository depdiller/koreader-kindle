local Device = require("device")
local _ = require("koassistant_gettext")
local logger = require("logger")
local Dialogs = require("koassistant_dialogs")
local Request = require("koassistant_request")
local showChatGPTDialog = Dialogs.showChatGPTDialog

local function attachHighlight(self, configuration)
  -- Add to highlight dialog if highlight feature is available
  if self.ui and self.ui.highlight then
    local highlight_features = self.settings:readSetting("features") or {}

    -- Main KOAssistant button (controlled separately from quick actions)
    if highlight_features.show_koassistant_in_highlight ~= false then
      self.ui.highlight:addToHighlightDialog("koassistant_dialog", function(reader_highlight_instance)
        return {
          text = _("Ask AI…") .. " (KOA)",
          enabled = Device:hasClipboard(),
          callback = function()
            local selection_data = Request.selectionData(reader_highlight_instance.selected_text)
            if not selection_data then return end
            local selected_text = selection_data.text
            local features = self.settings:readSetting("features") or {}
            local nearby = Dialogs.extractSurroundingContext(self.ui, selected_text,
                Request.extractionMode(features.dictionary_context_mode), features.dictionary_context_chars)
            reader_highlight_instance:onClose()
            self:ensureInitialized()
            self:updateConfigFromSettings()
            local compose = Request.compose(configuration, selection_data, nearby)
            showChatGPTDialog(self.ui, selected_text, compose, nil, self)
          end,
        }
      end)
      logger.info("Added KOAssistant to highlight dialog")
    else
      logger.info("KOAssistant: Main highlight button disabled")
    end

    -- Register quick actions for highlight menu (has its own toggle check)
    self:registerHighlightMenuActions()
  else
    logger.warn("Highlight feature not available, skipping highlight dialog integration")
  end
end

local function reopenXray(self)
  -- Only the handoff from the file browser survives plugin re-instantiation.
  local XrayBrowser = require("koassistant_xray_browser")
  local pending = XrayBrowser._pending_reopen
  if not pending then return end
  XrayBrowser._pending_reopen = nil
  self:_cancelXrayReopen()
  local document = self.ui and self.ui.document
  local book_file = document and document.file
  if not book_file or book_file ~= pending.book_file then return end

  local function reopen()
    -- A callback may already have left the queue when the document closes.
    if self._xray_reopen ~= reopen then return end
    self._xray_reopen = nil
    if not self.ui or self.ui.document ~= document or document.file ~= book_file then return end
    local ActionCache = require("koassistant_action_cache")
    local cached = ActionCache.getXrayCache(book_file)
    if cached then
      self:showCacheViewer({
        name = "X-Ray",
        key = "_xray_cache",
        data = cached,
        skip_stale_popup = true,
        navigate_to = pending.navigate_to,
      })
    end
  end
  self._xray_reopen = reopen
  local UIManager = require("ui/uimanager")
  UIManager:scheduleIn(0.5, reopen)
end

return function(self, configuration)
  attachHighlight(self, configuration)
  self:syncDictionaryBypass()
  self:registerToMainMenu()
  self.onReaderReady = function()
    self:registerToMainMenu()
    self:syncHighlightBypass()
    reopenXray(self)
    self:checkRecapReminder()
  end
end
