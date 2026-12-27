-- Request snapshots belong to one answer. A rerun must never change the displayed settings.
local Request = {}

function Request.needsVocabulary(action, features)
  return action.compact_view or action.dictionary_view or action.minimal_buttons
    or features.compact_view or features.dictionary_view or features.minimal_buttons
    or action.translate_view or features.translate_view
end

-- Keep runtime objects outside serializable features and retain the first source across retries.
function Request.remember(config, action, ui, plugin, base)
  local features = config and config.features
  if not features or not (features.compact_view or features.dictionary_view
      or features.minimal_buttons or features.translate_view or action.id == "explain") then return end
  config._rerun_action = action
  config._rerun_ui = ui
  config._rerun_plugin = plugin
  config._rerun_config = base
  if not features._original_context then
    features._original_context = features.dictionary_context or ""
    features._original_context_mode = features.dictionary_context_mode or "sentence"
  end
end

function Request.rerun(config, action)
  local current_action = config._rerun_action
  action = action or current_action
  local switching = action ~= current_action
  local base = config._rerun_config or config
  local request = {}
  for key, value in pairs(base) do
    if type(key) ~= "string" or not key:match("^_rerun_") then request[key] = value end
  end
  local features = {}
  for key, value in pairs(base.features or {}) do features[key] = value end
  request.features = features
  if switching then
    features.compact_view = nil
    features.dictionary_view = nil
    features.minimal_buttons = nil
    features.translate_view = nil
    features.translate_hide_quote = nil
    features.is_full_page_translate = nil
  end
  local displayed = config.features or {}
  features._original_context = displayed._original_context
  features._original_context_mode = displayed._original_context_mode
  return request, action
end

function Request.translation(config)
  local request = {}
  for key, value in pairs(config) do request[key] = value end
  local features = {}
  for key, value in pairs(config.features or {}) do
    if key ~= "selection_data" then features[key] = value end
  end
  request.features = features
  features._no_context_available = true
  features.is_full_page_translate = nil
  features.compact_view = nil
  features.dictionary_view = nil
  features.minimal_buttons = nil
  return request
end

function Request.splitNearbySelection(selection, nearby)
  if not selection or selection == "" or not nearby then return end
  -- The delimiters belong to the prompt. Format them only in the reader-facing copy.
  local first, last = nearby:find(">>>" .. selection .. "<<<", 1, true)
  if first then return nearby:sub(1, first - 1), nearby:sub(last + 1) end
end

function Request.hasNearbyText(selection, nearby, trim)
  if not nearby or trim(nearby) == "" then return false end
  local before, after = Request.splitNearbySelection(selection, nearby)
  if before then return trim(before .. after) ~= "" end
  return trim(nearby) ~= trim(selection or "")
end

local nearby_defaults = { explain = "explain", quick_define = "definition" }

function Request.nearbyDefaultKey(action)
  return action and nearby_defaults[action.id]
end

function Request.setRequestNearby(features, nearby, enabled)
  local mode = features._original_context_mode or features.dictionary_context_mode
  features._original_context = nearby
  features.dictionary_context_mode = enabled and (mode and mode ~= "none" and mode or "sentence") or "none"
  features.dictionary_context = enabled and nearby or ""
end

return Request
