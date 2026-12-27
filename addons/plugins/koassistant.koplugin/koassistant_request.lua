-- Request snapshots belong to one answer. A rerun must never change the displayed settings.
local Request = {}

local function copy(source)
  local result = {}
  for key, value in pairs(source or {}) do result[key] = value end
  return result
end

-- Keep KOReader positions and geometry objects intact when the highlight is released.
function Request.selectionData(selected, keep_all_fields)
  if not selected then return nil end
  if keep_all_fields then return copy(selected) end
  return {
    text = selected.text, pos0 = selected.pos0, pos1 = selected.pos1,
    sboxes = selected.sboxes, pboxes = selected.pboxes, ext = selected.ext,
    drawer = selected.drawer or "lighten", color = selected.color or "yellow",
  }
end

-- Even when nearby text is off, keep it available for the context toggle.
function Request.extractionMode(mode)
  return mode and mode ~= "none" and mode or "sentence"
end

-- A pending request owns its settings. Keep the captured selection on ordinary Send.
function Request.snapshot(config)
  local request = copy(config)
  request.features = copy(config.features)
  return request
end

local function withSelection(config, selection)
  local request = Request.snapshot(config)
  request.features.selection_data = selection
  return request
end

local function selectionRequest(config, selection)
  local request = withSelection(config, selection)
  local features = request.features
  features.is_general_context = nil
  features.is_book_context = nil
  features.is_multi_book_context = nil
  return request
end

function Request.compose(config, selection, nearby)
  local request = selectionRequest(config, selection)
  local features = request.features
  features.book_metadata = nil
  features.books_info = nil
  features._focused_composer = true
  features._compose_nearby_text = nearby
  features._compose_include_nearby = false
  return request
end

function Request.quick(config, selection, context, nearby, mode)
  local request = selectionRequest(config, selection)
  local features = request.features
  features.dictionary_context = context or ""
  features._original_context = nearby
  features._original_context_mode = mode
  return request
end

function Request.highlightBypass(config, selection, nearby, mode)
  local request = withSelection(config, selection)
  request.context = "highlight"
  if mode then
    local features = request.features
    features._original_context = nearby
    features._original_context_mode = mode
    features.dictionary_context = (features.dictionary_context_mode or "none") ~= "none" and nearby or ""
  end
  return request
end

-- A nested lookup has no reader context. A book lookup in mode "none" can still enable it.
function Request.dictionary(config, action, settings, language, selection, nearby, mode)
  local request = selectionRequest(config, selection)
  local features = request.features
  if mode then
    features.dictionary_context = mode ~= "none" and nearby or ""
    features._original_context = nearby
    features._original_context_mode = Request.extractionMode(mode)
  else
    features.dictionary_context = ""
    features._original_context = ""
    features._no_context_available = true
  end
  features.dictionary_language = language
  features.dictionary_context_mode = settings.dictionary_context_mode or "none"
  if settings.dictionary_disable_auto_save ~= false then features.storage_key = "__SKIP__" end
  if settings.dictionary_enable_streaming == false then features.enable_streaming = false end
  if action.compact_view or action.dictionary_view then features.minimal_buttons = action.minimal_buttons ~= false end
  return request
end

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
  local request = Request.snapshot(base)
  for key in pairs(request) do
    if type(key) == "string" and key:match("^_rerun_") then request[key] = nil end
  end
  local features = request.features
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
  local request = withSelection(config, nil)
  local features = request.features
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
  features.dictionary_context_mode = enabled and Request.extractionMode(mode) or "none"
  features.dictionary_context = enabled and nearby or ""
end

return Request
