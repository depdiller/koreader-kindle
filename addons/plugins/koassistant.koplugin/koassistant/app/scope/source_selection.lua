local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local Source = require("koassistant.app.scope.source_policy")
local Summary = require("koassistant.app.scope.summary")
local runAction = require("koassistant.app.scope.run_action")

--- Show unified action popup combining scope (full document / section) and source
--- (extract text / use summary / AI knowledge) selection in a single dialog.
--- Radio buttons via bullet prefixes; state changes rebuild the dialog.
--- @param action table: The action definition
--- @param action_id string: The action ID
--- @param opts table: { on_execute = function(state), for_highlight = boolean }
---   state = { source = "full_text"|"summary"|"ai_knowledge", scope = "full"|"section",
---             section_entry = table|nil, section_label = string|nil }
return function(plugin, configuration, action, action_id, opts)
  local action_name = action.text or action_id
  local cache = require("koassistant_action_cache")
  local prefix = cache.getSectionPrefix(action_id)
  local ui = plugin.ui
  local toc_available = ui and ui.document and ui.toc and ui.toc.toc and #ui.toc.toc > 0
  local options = Source.options(action, configuration and configuration.features or {},
      opts.for_highlight, prefix, toc_available)
  local state = Source.initial(options)
  local current_dialog
  local callbacks = {}

  local function readSummary()
    return Summary.read(plugin.ui, cache, state)
  end

  local function show()
    local summary = readSummary()
    local makeDialog = require("koassistant.app.scope.source_dialog")
    current_dialog = makeDialog(plugin, action, action_name, state, options, summary, callbacks, current_dialog)
    UIManager:show(current_dialog)
  end

  local function changeScope(scope, entry, label)
    state.scope = scope
    state.section_entry = entry
    state.section_label = label
    if state.source == "summary" or state.source == "section_summary" then
      local summary = {}
      if scope == "section" or state.source == "summary" or action.use_summary_cache == true then
        summary = readSummary()
      end
      Source.reselect(state, action, options, summary)
    end
    show()
  end

  function callbacks.close()
    UIManager:close(current_dialog)
  end

  function callbacks.selectScope(button)
    if button.enabled == false then return end
    if button.provider == "full" then
      if state.scope == "full" then return end
      callbacks.close()
      changeScope("full")
    elseif button.provider == "section" then
      callbacks.close()
      plugin:_showSectionPicker(action, {
        title = T(_("Select Section for %1"), action_name),
        on_select = function(entry)
          if opts.for_highlight then
            changeScope("section", entry, entry.title or "")
          else
            plugin:_showSectionNameInput(action, action_id, entry, {
              on_confirm = function(label)
                changeScope("section", entry, label)
              end,
            })
          end
        end,
      })
    end
  end

  function callbacks.selectSource(button)
    if button.enabled == false or button.provider == state.source then return end
    callbacks.close()
    state.source = button.provider
    show()
  end

  function callbacks.run()
    callbacks.close()
    runAction(plugin, action, action_id, opts, state, readSummary, cache)
  end

  show()
end
