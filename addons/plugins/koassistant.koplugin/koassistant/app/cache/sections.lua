local _ = require("koassistant_gettext")
local T = require("ffi/util").template

local formatRelativeTime = require("koassistant.app.cache.relative_time")
local Sections = {}

function Sections.available(ui, prefix)
  return prefix and ui and ui.document and ui.toc and ui.toc.toc and #ui.toc.toc > 0
end

local function label(ActionCache, sec, doc)
  local page_info = ActionCache.reconvertPageSummary(sec.data, doc)
  local sec_parts = {}
  if page_info and page_info ~= "" then
    table.insert(sec_parts, page_info)
  end
  local sec_rel = formatRelativeTime(sec.data.timestamp)
  if sec_rel ~= "" then
    table.insert(sec_parts, sec_rel)
  end
  local sec_detail = #sec_parts > 0 and " (" .. table.concat(sec_parts, ", ") .. ")" or ""
  return T(_("View \"%1\""), sec.label) .. sec_detail
end

-- Pass an explicit file for the generate-only dialog. The update dialog
-- resolves its sections against the open book when the user taps a row.
function Sections.matching(buttons, popup, doc, include_file)
  if not doc or not popup.prefix or not popup.file then return end
  local ActionCache = popup.cache
  for _idx, sec in ipairs(ActionCache.findMatchingSections(popup.file, doc, popup.prefix)) do
    table.insert(buttons, {{
      text = label(ActionCache, sec, doc),
      callback = function()
        popup.close()
        popup.plugin:viewCachedAction(popup.action, popup.id, sec.data, {
          skip_stale_popup = true,
          file = include_file and popup.file or nil,
          section_key = sec.key,
          section_label = sec.label,
        })
      end,
    }})
  end
end

function Sections.choices(buttons, popup)
  local ActionCache = popup.cache
  local self = popup.plugin
  local action, action_id = popup.action, popup.id
  local action_name = popup.name
  local sec_count = ActionCache.getSectionCount(popup.file, popup.prefix)
  if sec_count > 0 then
    table.insert(buttons, {{
      text = string.format("%s (%d)", ActionCache.getSectionGroupName(action_id) or action_name, sec_count),
      callback = function()
        popup.close()
        self:_showSectionList(action, action_id)
      end,
    }})
  end
  table.insert(buttons, {{
    text = _("Focus on a section…"),
    callback = function()
      popup.close()
      if self:_checkRequirements(action) then return end
      self:_showSectionPicker(action, {
        title = T(_("Select Section for %1"), action_name),
        on_select = function(entry)
          self:_showSectionNameInput(action, action_id, entry)
        end,
      })
    end,
  }})
end

return Sections
