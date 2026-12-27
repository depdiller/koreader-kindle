local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local confirmReplace = require("koassistant.app.scope.confirm_replace")

local function execute(plugin, action, action_id, opts, state)
  if state.scope == "section" and state.section_entry and not opts.for_highlight then
    plugin:_executeSectionAction(action, action_id, state.section_entry, state.section_label, {
      source_mode = state.source == "section_summary" and "summary" or state.source,
    })
    return
  end
  if state.scope == "full" and not opts.for_highlight then
    -- Incremental actions handle update/redo downstream.
    local file = plugin.ui and plugin.ui.document and plugin.ui.document.file
    local cache = require("koassistant_action_cache")
    local existing = file and not action.update_prompt and cache.get(file, action_id)
    if existing and existing.result then
      local title = T(_("A full-document %1 already exists. Replace it?"), action.text or action_id)
      confirmReplace(title, function()
        opts.on_execute(state)
      end)
      return
    end
  end
  opts.on_execute(state)
end

-- Wait until the generated summary has been saved before executing the action.
return function(plugin, action, action_id, opts, state, read_summary, cache)
  local function continueWithAction()
    execute(plugin, action, action_id, opts, state)
  end
  if state.source == "section_summary" then
    local cache_label = state.section_label:gsub(":", "-")
    local scope = plugin:_buildSectionScope(
        state.section_entry, state.section_label, cache_label, cache.SECTION_PREFIXES.summary)
    plugin:_generateSummaryAndContinue(function()
      state.source = "summary"
      continueWithAction()
    end, scope)
  elseif state.source == "summary" and not read_summary().available then
    plugin:_generateSummaryAndContinue(continueWithAction)
  else
    continueWithAction()
  end
end
