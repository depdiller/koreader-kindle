local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local formatRelativeTime = require("koassistant.app.cache.relative_time")

local Progress = {}

function Progress.current(ui)
  if ui and ui.document then
    local ContextExtractor = require("koassistant_context_extractor")
    local extractor = ContextExtractor:new(ui)
    return extractor:getReadingProgress()
  end
end

function Progress.updateLabel(action_name, cached_entry, current_progress)
  -- Determine update vs redo based on progress delta
  local update_text
  local cached_progress = cached_entry.progress_decimal or 0
  if current_progress and current_progress.decimal > cached_progress + 0.01 then
    update_text = T(_("Update %1 (to %2)"), action_name, current_progress.formatted)
  elseif current_progress then
    update_text = T(_("Redo %1 (to %2)"), action_name, current_progress.formatted)
  else
    update_text = T(_("Redo %1"), action_name)
  end
  return update_text
end

local function detail(page, timestamp)
  local parts = {}
  if page then table.insert(parts, page) end
  local age = formatRelativeTime(timestamp)
  if age ~= "" then table.insert(parts, age) end
  if #parts == 0 then return "" end
  return " (" .. table.concat(parts, ", ") .. ")"
end

function Progress.cached(cached_entry)
  local page
  if cached_entry.progress_decimal and cached_entry.progress_decimal < 1.0 then
    page = math.floor(cached_entry.progress_decimal * 100 + 0.5) .. "%"
  end
  return detail(page, cached_entry.timestamp)
end

function Progress.section(page, data, keep_empty)
  if page == "" and not keep_empty then page = nil end
  return detail(page, data.timestamp)
end

return Progress
