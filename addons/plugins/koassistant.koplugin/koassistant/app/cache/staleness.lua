local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")

local formatRelativeTime = require("koassistant.app.cache.relative_time")

local function notice(data, current)
  local cache_pct = math.floor(data.progress_decimal * 100 + 0.5)
  local rel_time = formatRelativeTime(data.timestamp)
  local info_text = T(_("X-Ray covers to %1%"), cache_pct)
  if rel_time ~= "" then
    info_text = info_text .. " (" .. rel_time .. ")"
  end
  info_text = info_text .. "\n" .. T(_("You're now at %1%."), current.percent)
  return info_text
end

local function prompt(self, XrayBrowser, data, current, book_file)
  local cached_dec = data.progress_decimal
  local stale_dialog
  stale_dialog = ButtonDialog:new{
    title = notice(data, current),
    buttons = {
      {{
        text = T(_("Update X-Ray (to %1)"), current.formatted),
        callback = function()
          UIManager:close(stale_dialog)
          if XrayBrowser.menu then
            UIManager:close(XrayBrowser.menu)
          end
          local action = self.action_service:getAction("book", "xray")
          if action then
            if self:_checkRequirements(action) then return end
            self:_executeBookLevelActionDirect(action, "xray")
          end
        end,
      }},
      {{
        text = _("Don't remind me this session"),
        callback = function()
          UIManager:close(stale_dialog)
          -- Suppress for this session until X-Ray is updated
          if not self._xray_stale_dismissed then
            self._xray_stale_dismissed = {}
          end
          self._xray_stale_dismissed[book_file] = cached_dec
        end,
      }},
    },
  }
  UIManager:show(stale_dialog)
end

-- Remind only when the viewer still refers to the current document.
return function(self, XrayBrowser, browser_ui, cache_info)
  local ce_ok, ContextExtractor
  if browser_ui and browser_ui.document then
    ce_ok, ContextExtractor = pcall(require, "koassistant_context_extractor")
  end

  -- Progress staleness popup (not suppressed by caller,
  -- e.g. showCacheActionPopup already showed update option)
  if not cache_info.skip_stale_popup
      and not cache_info.data.full_document
      and ce_ok and ContextExtractor
      and self.ui and self.ui.document
      and cache_info.data.progress_decimal then
    local extractor = ContextExtractor:new(self.ui)
    local current = extractor:getReadingProgress()
    local cached_dec = cache_info.data.progress_decimal
    -- Check session-based dismiss (keyed by book + cached progress)
    local book_file = self.ui.document.file
    local dismissed = self._xray_stale_dismissed
      and self._xray_stale_dismissed[book_file] == cached_dec
    if not dismissed and current.decimal - cached_dec > 0.08 then
      prompt(self, XrayBrowser, cache_info.data, current, book_file)
    end
  end
end
