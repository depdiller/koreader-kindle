local ButtonDialog = require("ui/widget/buttondialog")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local groups = require("koassistant.viewer.artifact_groups")

local function sections(self, captured, ActionCache)
    local xray = captured.is_section_xray_group
    local type_label = ActionCache.SECTION_TYPE_LABELS
        and ActionCache.SECTION_TYPE_LABELS[captured.section_type] or captured.section_type
    local sec_buttons = {}
    for _idx2, sec in ipairs(captured.data) do
      if sec.key ~= captured._excluded_section_key then
        local cap_sec = sec
        local sec_label = cap_sec.label or cap_sec.key
        local sec_doc = self._plugin and self._plugin.ui and self._plugin.ui.document
        local page_info = cap_sec.data and ActionCache.reconvertPageSummary(cap_sec.data, sec_doc) or ""
        local sec_display = page_info ~= "" and (sec_label .. " (" .. page_info .. ")") or sec_label
        table.insert(sec_buttons, {{
          text = sec_display,
          callback = function()
            UIManager:close(self._section_group_dialog)
            UIManager:close(self._artifacts_dialog)
            self:onClose()
            if self._plugin then
              self._plugin:showCacheViewer({
                name = xray and sec_label or T(_("Section %1: %2"), type_label, sec_label),
                key = cap_sec.key, data = cap_sec.data,
                book_title = self._artifact_book_title,
                book_author = self._artifact_book_author,
                file = self._artifact_file })
            end
          end,
        }})
      end
    end
    if #sec_buttons == 0 then return end
    local names = ActionCache.SECTION_GROUP_NAMES
    local title = xray and _("View Section X-Rays")
        or (names and names[captured.section_type]) or (captured.section_type .. " sections")
    self._section_group_dialog = ButtonDialog:new{ title = title, buttons = sec_buttons }
    UIManager:show(self._section_group_dialog)
end

local function open(self, captured, ActionCache, ChatGPTViewer)
    if not (captured.is_section_group or captured.is_wiki_group or captured.is_pinned_group) then
      UIManager:close(self._artifacts_dialog)
    end
    if captured.is_section_xray_group or captured.is_section_group then
        sections(self, captured, ActionCache)
    elseif captured.is_wiki_group then
        groups.wiki(self, captured, ChatGPTViewer)
    elseif captured.is_pinned_group then
        groups.pinned(self, captured, ChatGPTViewer)
    elseif self._plugin then
      self:onClose()
      if captured.is_per_action then
        self._plugin:viewCachedAction(
          { text = captured.name }, captured.key, captured.data,
          { file = self._artifact_file, book_title = self._artifact_book_title,
            book_author = self._artifact_book_author })
      else
        self._plugin:showCacheViewer({
          name = captured.name, key = captured.key, data = captured.data,
          book_title = self._artifact_book_title, book_author = self._artifact_book_author,
          file = self._artifact_file })
      end
    end
end

return function(self, simple_view_row1, ChatGPTViewer)
    -- Artifacts button (cross-navigate to other cached artifacts for the same book)
    if self._artifact_file then
      local ActionCache = require("koassistant_action_cache")
      local open_doc = self._plugin and self._plugin.ui and self._plugin.ui.document or nil
      local other_artifacts = ActionCache.getAvailableArtifactsWithPinned(self._artifact_file, self._artifact_key, open_doc)
      if #other_artifacts > 0 then
        table.insert(simple_view_row1, {
          text = _("Artifacts"),
          id = "artifacts",
          callback = function()
            local ButtonDialog = require("ui/widget/buttondialog")
            local art_buttons = {}
            for _idx, art in ipairs(other_artifacts) do
              local captured = art
              local label = captured.name
              table.insert(art_buttons, {{
                text = label,
                callback = function() open(self, captured, ActionCache, ChatGPTViewer) end,
              }})
            end
            table.insert(art_buttons, {{
              text = _("Cancel"),
              callback = function() UIManager:close(self._artifacts_dialog) end,
            }})
            self._artifacts_dialog = ButtonDialog:new{
              title = _("Other Artifacts"),
              buttons = art_buttons,
            }
            UIManager:show(self._artifacts_dialog)
          end,
          hold_callback = self.default_hold_callback,
        })
      end
    end
end
